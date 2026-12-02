package com.alliskyline.stepxkit;

import java.io.ByteArrayOutputStream;
import java.io.Closeable;
import java.io.DataInputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.math.BigInteger;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.net.SocketTimeoutException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.security.KeyFactory;
import java.security.KeyPair;
import java.security.KeyPairGenerator;
import java.security.PrivateKey;
import java.security.Signature;
import java.security.interfaces.RSAPublicKey;
import java.security.spec.PKCS8EncodedKeySpec;
import java.util.Base64;

/**
 * AdbClient —— 最小 adb host 客户端（纯 Java，无 AndroidX），用于「本机 adb 回环」：
 * 连接 127.0.0.1 上由 persist.adb.tcp.port 开出来的 adbd → RSA 认证 → 以 shell 身份执行命令。
 *
 * 为什么需要它：点火（CVE-2026-99491 via /dev/uhid）必须以 shell 域运行，而 App 自身是 untrusted_app。
 * 有了本机回环 adb，App 在 BOOT_COMPLETED 后自己就能拿到 shell，不再依赖 Shizuku 或电脑。
 *
 * 协议依据：packages/modules/adb（adb.cpp / transport.cpp / client/auth.cpp / daemon/auth.cpp）
 *  - CNXN(version=0x01000001, maxdata, "host::")
 *  - AUTH：TOKEN(20B) → SIGNATURE(RSA PKCS#1 v1.5 SHA-1) → 再收到 TOKEN 则发 RSAPUBLICKEY
 *    （mincrypt RSAPublicKey 524 字节的 base64 + " user@host"，单行、NUL 结尾）
 *  - OPEN "shell:<cmd>" → OKAY → WRTE* → CLSE；本客户端不声明 shell_v2，所以输出是 legacy 合并流
 */
final class AdbClient implements Closeable {
    static final String DEFAULT_HOST = "127.0.0.1";
    static final int DEFAULT_PORT = 5555;
    static final String KEY_COMMENT = "stepxkit@local";

    private static final int A_CNXN = 0x4e584e43, A_AUTH = 0x48545541, A_OPEN = 0x4e45504f,
            A_OKAY = 0x59414b4f, A_CLSE = 0x45534c43, A_WRTE = 0x45545257;
    private static final int A_VERSION = 0x01000001, MAX_PAYLOAD = 256 * 1024;
    private static final int AUTH_TOKEN = 1, AUTH_SIGNATURE = 2, AUTH_RSAPUBLICKEY = 3;
    private static final byte[] NONE = new byte[0];

    private final Socket sock;
    private final DataInputStream in;
    private final OutputStream out;
    private final PrivateKey priv;
    private final String pubkeyB64;
    private int nextLocalId = 1;

    private AdbClient(String host, int port, KeyPair kp, int timeoutMs) throws IOException {
        sock = new Socket();
        sock.connect(new InetSocketAddress(host, port), timeoutMs);
        sock.setSoTimeout(timeoutMs);
        in = new DataInputStream(sock.getInputStream());
        out = sock.getOutputStream();
        priv = kp.getPrivate();
        pubkeyB64 = encodeAndroidPubkey((RSAPublicKey) kp.getPublic());
    }

    /** 建立已认证的连接。密钥文件不存在则生成 RSA-2048 并保存（PKCS#8 PEM）。 */
    static AdbClient connect(File keyFile, int timeoutMs) throws Exception {
        return connect(DEFAULT_HOST, DEFAULT_PORT, keyFile, timeoutMs);
    }
    static AdbClient connect(String host, int port, File keyFile, int timeoutMs) throws Exception {
        KeyPair kp = loadOrCreateKey(keyFile);
        AdbClient c = new AdbClient(host, port, kp, timeoutMs);
        try { c.handshake(); } catch (Exception e) { try { c.close(); } catch (IOException ignored) {} throw e; }
        return c;
    }
    /**
     * 本机回环：依次尝试 IPv6 回环 ::1（kit.sh adb-hardening 之后 adbd 只监听这里）和 IPv4 127.0.0.1
     * （persist.adb.tcp.port 默认监听所有接口时两者都通）。密钥文件只生成一次。
     */
    static AdbClient connectLoopback(File keyFile, int timeoutMs) throws Exception {
        KeyPair kp = loadOrCreateKey(keyFile);
        StringBuilder why = new StringBuilder();
        for (String host : new String[]{"::1", "127.0.0.1"}) {
            AdbClient c = null;
            try {
                c = new AdbClient(host, DEFAULT_PORT, kp, timeoutMs);
                c.handshake();
                return c;
            } catch (Exception e) {
                why.append(host).append(": ").append(e.getMessage() == null ? e.toString() : e.getMessage()).append("; ");
                if (c != null) try { c.close(); } catch (IOException ignored) {}
            }
        }
        throw new IOException("adb: 无法连接本机 adbd — " + why);
    }

    // ---------------- 握手 ----------------
    private void handshake() throws Exception {
        send(A_CNXN, A_VERSION, MAX_PAYLOAD, "host::".getBytes(StandardCharsets.UTF_8));
        boolean sigSent = false, pubSent = false;
        while (true) {
            Packet p = read();
            if (p.cmd == A_CNXN) return;                        // 已连接（密钥已授权）
            if (p.cmd == A_AUTH && p.arg0 == AUTH_TOKEN) {
                if (!sigSent) { sigSent = true; send(A_AUTH, AUTH_SIGNATURE, 0, signToken(p.data)); continue; }
                if (!pubSent) {
                    pubSent = true;
                    // 设备端会弹出「允许 USB 调试？」，用户勾「始终允许」后才会收到 CNXN；拒绝则连接被关
                    send(A_AUTH, AUTH_RSAPUBLICKEY, 0, (pubkeyB64 + " " + KEY_COMMENT + "\0").getBytes(StandardCharsets.UTF_8));
                    continue;
                }
                throw new IOException("adbd 再次要求认证（本机密钥未授权）");
            }
            throw new IOException("adb: 意外的包 " + cmdName(p.cmd) + " arg0=" + p.arg0 + " arg1=" + p.arg1 + " len=" + p.data.length);
        }
    }
    private byte[] signToken(byte[] token) throws Exception {
        Signature s = Signature.getInstance("SHA1withRSA");   // 对应 RSA_sign(NID_sha1, …)
        s.initSign(priv); s.update(token); return s.sign();
    }

    // ---------------- shell ----------------
    /**
     * 以 shell 身份执行 argv（每个参数单引号包裹，交给设备端 /system/bin/sh -c），
     * 返回与 ShellService 相同的格式："输出\n== rc=N ==\n"。超时抛 SocketTimeoutException。
     */
    boolean isOpen() { return sock.isConnected() && !sock.isClosed(); }

    synchronized String runArgv(String[] argv, int timeoutSec) throws Exception {
        StringBuilder sb = new StringBuilder();
        for (String a : argv) { if (sb.length() > 0) sb.append(' '); sb.append('\'').append(a.replace("'", "'\\''")).append('\''); }
        sb.append("; echo \"__RC=$?\"");
        String raw = shell(sb.toString(), timeoutSec);
        int rc = -1;
        java.util.regex.Matcher m = java.util.regex.Pattern.compile("__RC=(\\d+)\\s*$").matcher(raw.trim());
        if (m.find()) { rc = Integer.parseInt(m.group(1)); raw = raw.substring(0, m.start()); }
        return raw + "\n== rc=" + rc + " ==\n";
    }

    /** 执行一条 shell 命令串（legacy shell 服务，stdout+stderr 合并）。 */
    synchronized String shell(String command, int timeoutSec) throws Exception {
        int localId = nextLocalId++;
        send(A_OPEN, localId, 0, ("shell:" + command + "\0").getBytes(StandardCharsets.UTF_8));
        ByteArrayOutputStream bo = new ByteArrayOutputStream();
        long deadline = System.currentTimeMillis() + (timeoutSec <= 0 ? 300 : timeoutSec) * 1000L;
        sock.setSoTimeout(1000);
        while (true) {
            Packet p;
            try { p = read(); } catch (SocketTimeoutException poll) {
                if (System.currentTimeMillis() > deadline) throw new SocketTimeoutException("adb shell 超时");
                continue;
            } catch (IOException broken) {
                // 已经收到过输出说明命令跑起来了（多半是 adbd 被 adb-hardening 重启掐断了收尾的 CLSE）：按完成处理，不抛出，
                // 否则上层会重试一条不幂等的命令（例如再来一次软重启）
                if (bo.size() > 0) break;
                throw broken;
            }
            if (p.cmd == A_OKAY && p.arg1 == localId) continue;
            if (p.cmd == A_WRTE && p.arg1 == localId) { bo.write(p.data, 0, p.data.length); send(A_OKAY, p.arg0, localId, NONE); continue; }
            if (p.cmd == A_CLSE && p.arg1 == localId) { send(A_CLSE, p.arg0, localId, NONE); break; }
        }
        return new String(bo.toByteArray(), StandardCharsets.UTF_8);
    }

    // ---------------- 包读写 ----------------
    private static final class Packet { int cmd, arg0, arg1; byte[] data; }
    private Packet read() throws IOException {
        byte[] h = new byte[24];
        in.readFully(h);
        Packet p = new Packet();
        p.cmd = le32(h, 0); p.arg0 = le32(h, 4); p.arg1 = le32(h, 8);
        int len = le32(h, 12), magic = le32(h, 20);
        if (magic != (p.cmd ^ 0xffffffff)) throw new IOException("adb: bad magic");
        if (len < 0 || len > MAX_PAYLOAD) throw new IOException("adb: bad length " + len);
        p.data = new byte[len];
        if (len > 0) in.readFully(p.data);
        return p;
    }
    private void send(int cmd, int arg0, int arg1, byte[] data) throws IOException {
        byte[] h = new byte[24];
        put32(h, 0, cmd); put32(h, 4, arg0); put32(h, 8, arg1); put32(h, 12, data.length);
        long sum = 0; for (byte b : data) sum += b & 0xff;            // legacy checksum = byte sum
        put32(h, 16, (int) sum); put32(h, 20, cmd ^ 0xffffffff);
        out.write(h); if (data.length > 0) out.write(data); out.flush();
    }
    private static int le32(byte[] b, int o) { return (b[o] & 0xff) | ((b[o + 1] & 0xff) << 8) | ((b[o + 2] & 0xff) << 16) | ((b[o + 3] & 0xff) << 24); }
    private static void put32(byte[] b, int o, int v) { b[o] = (byte) v; b[o + 1] = (byte) (v >>> 8); b[o + 2] = (byte) (v >>> 16); b[o + 3] = (byte) (v >>> 24); }
    private static String cmdName(int c) { return String.format("0x%08x('%c%c%c%c')", c, (char) (c & 0xff), (char) ((c >> 8) & 0xff), (char) ((c >> 16) & 0xff), (char) ((c >> 24) & 0xff)); }
    @Override public void close() throws IOException { try { sock.close(); } catch (IOException ignored) {} }

    // ---------------- 密钥 ----------------
    static File keyFile(File filesDir) { return new File(filesDir, "adbkey"); }

    static synchronized KeyPair loadOrCreateKey(File keyFile) throws Exception {
        KeyFactory kf = KeyFactory.getInstance("RSA");
        if (keyFile.isFile()) {
            String pem = new String(Files.readAllBytes(keyFile.toPath()), StandardCharsets.UTF_8)
                    .replace("-----BEGIN PRIVATE KEY-----", "").replace("-----END PRIVATE KEY-----", "").replaceAll("\\s+", "");
            PrivateKey priv = kf.generatePrivate(new PKCS8EncodedKeySpec(Base64.getDecoder().decode(pem)));
            if (!(priv instanceof java.security.interfaces.RSAPrivateCrtKey)) throw new IllegalStateException("adbkey 不是 RSA CRT 私钥");
            java.security.interfaces.RSAPrivateCrtKey crt = (java.security.interfaces.RSAPrivateCrtKey) priv;
            return new KeyPair(kf.generatePublic(new java.security.spec.RSAPublicKeySpec(crt.getModulus(), crt.getPublicExponent())), priv);
        }
        KeyPairGenerator kpg = KeyPairGenerator.getInstance("RSA");
        kpg.initialize(2048);
        KeyPair kp = kpg.generateKeyPair();
        String pem = "-----BEGIN PRIVATE KEY-----\n" + Base64.getMimeEncoder(64, "\n".getBytes(StandardCharsets.UTF_8)).encodeToString(kp.getPrivate().getEncoded()) + "\n-----END PRIVATE KEY-----\n";
        try (FileOutputStream fo = new FileOutputStream(keyFile)) { fo.write(pem.getBytes(StandardCharsets.UTF_8)); }
        try (FileOutputStream fo = new FileOutputStream(keyFile.getPath() + ".pub")) {
            fo.write((encodeAndroidPubkey((RSAPublicKey) kp.getPublic()) + " " + KEY_COMMENT + "\n").getBytes(StandardCharsets.UTF_8));
        }
        return kp;
    }

    /** 设备端 adb_keys 里的格式：mincrypt RSAPublicKey（524 字节）→ 单行 base64。 */
    static String encodeAndroidPubkey(RSAPublicKey pub) {
        BigInteger n = pub.getModulus();
        int words = n.bitLength() / 32;                       // 2048-bit → 64
        BigInteger two32 = BigInteger.ONE.shiftLeft(32);
        BigInteger n0inv = n.modInverse(two32).negate().mod(two32);
        BigInteger rr = BigInteger.ONE.shiftLeft(2 * n.bitLength()).mod(n);   // R^2 mod N, R = 2^(bits)
        byte[] out = new byte[4 + 4 + 256 + 256 + 4];
        put32(out, 0, words);
        put32(out, 4, n0inv.intValue());
        le256(out, 8, n);
        le256(out, 264, rr);
        put32(out, 520, pub.getPublicExponent().intValue());
        return Base64.getEncoder().encodeToString(out);
    }
    private static void le256(byte[] dst, int off, BigInteger v) {
        byte[] be = v.toByteArray();                          // big-endian，可能带 1 个前导 0x00
        int start = (be.length > 1 && be[0] == 0) ? 1 : 0;
        int len = be.length - start;
        if (len > 256) throw new IllegalArgumentException("modulus too large");
        for (int i = 0; i < len; i++) dst[off + i] = be[start + len - 1 - i];
    }
}
