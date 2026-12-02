package com.alliskyline.stepxkit;

import android.content.Context;
import android.content.pm.PackageManager;
import android.content.res.AssetManager;

import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.net.SocketTimeoutException;
import java.util.ArrayList;
import java.util.List;

/**
 * 本机 adb 回环：App 自己当 adb 客户端连 127.0.0.1:5555（adbd 由 persist.adb.tcp.port 开出来），
 * 拿到 shell 域后就能点火 / 以 shell→su 执行 root 命令，不依赖 Shizuku 或电脑。
 * 前提（一次性，需 root）：setprop persist.adb.tcp.port 5555；首次连接在「允许 USB 调试？」里勾「始终允许」。
 */
final class Loopback {
    static final int PORT = AdbClient.DEFAULT_PORT;
    static final String KIT_DIR = "/data/local/tmp/stepx-kit";
    /** 最近一次失败原因（诊断显示用） */
    static volatile String lastError = "";

    private Loopback() {}

    /**
     * 实测（StepOS Android 16）：adbd 对**每一条新的 TCP 连接**都弹「允许 USB 调试？」，连 adb_keys 里已授权的密钥也不例外
     * （USB 不弹）。所以认证连接必须复用：整个流程只在第一次连时弹一次。
     */
    private static final Object lock = new Object();
    private static AdbClient cached;

    /** 端口是否开着：只建 TCP 连接、不发任何 adb 包 → 不会弹授权框。UI 刷新/判断用这个。 */
    static boolean configured() {
        for (String host : new String[]{"::1", "127.0.0.1"}) {
            Socket s = new Socket();
            try { s.connect(new InetSocketAddress(host, PORT), 400); return true; }
            catch (Exception ignored) {}
            finally { try { s.close(); } catch (IOException ignored) {} }
        }
        return false;
    }
    /** 已有可复用的已认证连接（不新建连接，不弹框）。 */
    static boolean connected() { synchronized (lock) { return cached != null && cached.isOpen(); } }

    private static AdbClient acquire(Context ctx) throws Exception {
        synchronized (lock) {
            if (cached != null && cached.isOpen()) return cached;
            if (cached != null) { try { cached.close(); } catch (IOException ignored) {} cached = null; }
            File key = AdbClient.keyFile(ctx.getFilesDir());
            try {
                // 首次连接要等用户点弹窗，给 30s
                cached = AdbClient.connectLoopback(key, 30000);
                lastError = "";
                return cached;
            } catch (SocketTimeoutException e) { lastError = "等待授权超时：请在弹窗「允许 USB 调试？」点允许（本 ROM 每条新连接弹一次）"; throw e; }
            catch (IOException e) { lastError = e.getMessage() == null ? e.toString() : e.getMessage(); throw e; }
        }
    }

    /** 以 shell 身份执行 argv，返回 "输出\n== rc=N ==\n"；连接/认证失败返回 null（原因见 lastError）。 */
    static String run(Context ctx, String[] argv, int timeoutSec) {
        for (int attempt = 0; attempt < 2; attempt++) {
            AdbClient c;
            try { c = acquire(ctx); } catch (Exception e) { return null; }
            try {
                return c.runArgv(argv, timeoutSec);
            } catch (SocketTimeoutException e) {       // 命令超时，不是连接问题
                lastError = "命令超时"; return null;
            } catch (IOException e) {                    // 连接被掐（如 adb-hardening 重启了 adbd）：丢缓存重试一次
                synchronized (lock) { if (cached == c) cached = null; try { c.close(); } catch (IOException ignored) {} }
                lastError = "连接断开：" + e;
            } catch (Exception e) { lastError = e.toString(); return null; }
        }
        return null;
    }

    /** 直接跑一条 shell 命令串（不经 argv 拼接）。 */
    static String shell(Context ctx, String command, int timeoutSec) {
        try { AdbClient c = acquire(ctx); return c.shell(command, timeoutSec); }
        catch (Exception e) { lastError = e.toString(); return null; }
    }

    /** 把 oneroot 套件复制到应用外部目录并生成 fire.sh（以 shell 身份运行它即可点火）。返回 fire.sh 路径。 */
    static File prepareFireScript(Context ctx) throws IOException {
        File kitDir = new File(ctx.getFilesDir(), "kit");
        File ext = ctx.getExternalFilesDir("oneroot");
        if (ext == null || (!ext.isDirectory() && !ext.mkdirs())) throw new IOException("mkdir " + ext);
        copyDir(new File(kitDir, "oneroot"), ext);
        String lib = ctx.getApplicationInfo().nativeLibraryDir + "/libstepx_exp.so";
        String fire = "#!/system/bin/sh\n"
                + "SRC=\"" + ext.getAbsolutePath() + "\"\n"
                + "D=/data/local/tmp/oneroot; mkdir -p $D /sdcard/Download/DSH-Go\n"
                + "cp -f $SRC/*.sh $SRC/ko-syms-*.txt $SRC/profile.*.json $D/ 2>/dev/null\n"
                + "cp -f \"" + lib + "\" $D/exp && chmod 755 $D/exp\n"
                + "cd $D && MODE=real_cred SPRAY_BACK=uhid sh $D/one.sh\n";
        File f = new File(ext, "fire.sh");
        try (OutputStream ou = new FileOutputStream(f)) { ou.write(fire.getBytes("UTF-8")); }
        return f;
    }

    // ---------------- assets ----------------
    /**
     * 释放 assets 到 filesDir/kit：
     *   assets/kit/*      → files/kit/*            （kit.sh / install.sh / gms 配置 XML）
     *   assets/gms/*      → files/kit/gms/*        （GMS 三件套，两者合并到同一目录）
     *   assets/oneroot/*  → files/kit/oneroot/*
     *   assets/manager/*  → files/kit/manager/*
     * 旧版曾把 kit 资源放到 files/kit/kit/，导致「安装 GMS」找不到 install.sh（rc=127），
     * 所以这里以 install.sh + kit.sh 是否就位作为完成标志，不只看目录。
     */
    static boolean extractAssets(Context ctx, java.util.function.Consumer<String> log) {
        File files = ctx.getFilesDir();
        File kit = new File(files, "kit");
        File marker = new File(files, ".assets_v" + version(ctx));
        if (marker.exists() && new File(kit, "install.sh").isFile() && new File(kit, "kit.sh").isFile()) return true;
        log.accept("释放资源（GMS 约 290 MB）…\n");
        try {
            deleteRec(new File(kit, "kit"));   // 清理旧版的双重目录，避免混淆
            copyAssets(ctx, "kit"); copyAssets(ctx, "gms"); copyAssets(ctx, "oneroot"); copyAssets(ctx, "manager");
            if (!new File(kit, "install.sh").isFile() || !new File(kit, "kit.sh").isFile())
                throw new IOException("assets 里没有 kit.sh / install.sh");
            if (!marker.exists()) marker.createNewFile();
            log.accept("资源释放完成 ✅\n"); return true;
        } catch (Exception e) { log.accept("资源释放失败：" + e + "\n"); return false; }
    }
    private static void copyAssets(Context ctx, String top) throws IOException {
        AssetManager am = ctx.getAssets(); List<String> files = new ArrayList<>(); listAssets(am, top, files);
        File base = new File(ctx.getFilesDir(), "kit");
        boolean force = "kit".equals(top);   // kit 里都是小文件（脚本/XML），每次覆盖，保证脚本最新
        for (String rel : files) {
            String sub = force ? rel.substring(top.length() + 1) : rel;   // 只有 kit 去掉重复的一层
            File dst = new File(base, sub); File parent = dst.getParentFile();
            if (parent != null && !parent.isDirectory() && !parent.mkdirs()) throw new IOException("mkdir " + parent);
            if (!force && dst.isFile() && dst.length() > 0) continue;
            try (InputStream in = am.open(rel); OutputStream ou = new FileOutputStream(dst)) { byte[] buf = new byte[1 << 16]; int n; while ((n = in.read(buf)) > 0) ou.write(buf, 0, n); }
        }
    }
    private static void deleteRec(File f) {
        if (f == null || !f.exists()) return;
        File[] kids = f.listFiles();
        if (kids != null) for (File k : kids) deleteRec(k);
        //noinspection ResultOfMethodCallIgnored
        f.delete();
    }
    private static void listAssets(AssetManager am, String path, List<String> out) throws IOException {
        String[] names = am.list(path); if (names == null || names.length == 0) { out.add(path); return; }
        for (String n : names) listAssets(am, path + "/" + n, out);
    }
    private static int version(Context ctx) { try { return ctx.getPackageManager().getPackageInfo(ctx.getPackageName(), 0).versionCode; } catch (Exception e) { return 1; } }

    // ---------------- 流程互斥：一键完成 与 开机自启 不能同时跑 ----------------
    // 原因：两者共用同一条回环连接；kit.sh 末尾的 adb-hardening 会重启 adbd 掐断连接，
    // 另一个流程的命令就会失败并触发"新连接→授权弹窗→超时"。
    private static final java.util.concurrent.atomic.AtomicBoolean flowRunning = new java.util.concurrent.atomic.AtomicBoolean(false);
    private static volatile String flowOwner = "";
    /** 尝试占用流程；被占用返回 false（owner 记在 lastError 里）。 */
    static boolean flowTryStart(String who) {
        if (flowRunning.compareAndSet(false, true)) { flowOwner = who; return true; }
        lastError = "「" + flowOwner + "」正在运行";
        return false;
    }
    static boolean flowBusy() { return flowRunning.get(); }
    static String flowOwner() { return flowOwner; }
    static void flowDone() { flowRunning.set(false); flowOwner = ""; }
    /** 追加到外部存储的 app.log（诊断用，adb 可读）。 */
    static synchronized void fileLog(Context ctx, String s) {
        File ext = ctx.getExternalFilesDir(null);
        File f = ext == null ? new File(ctx.getFilesDir(), "app.log") : new File(ext, "app.log");
        try (FileOutputStream fo = new FileOutputStream(f, true)) { fo.write(s.getBytes("UTF-8")); } catch (IOException ignored) {}
    }

    // ---------------- kit.sh 脱离 App 运行 ----------------
    // kill system_server 会连带杀掉 App 进程（zygote 重启）→ 回环连接断 → adbd 掐掉正在跑的 shell 子进程，
    // 脚本在 kill 之后就没了（pm enable / 相机预热 / adb-hardening 都不会执行）。所以 kit.sh gms/all 必须
    // setsid+nohup 脱离会话跑，输出写到 run.log，结束后拷到 App 外部目录供下次启动读取。
    static File kitRunLog(Context ctx) {
        File ext = ctx.getExternalFilesDir(null);
        return ext == null ? null : new File(ext, "kit-run.log");
    }
    /** 生成"后台以 root 跑 kit.sh <sub>"的命令串；无法拿到外部目录时返回 null。 */
    static String kitDetachedCmd(Context ctx, String sub) {
        File log = kitRunLog(ctx);
        if (log == null) return null;
        String d = "/data/local/tmp/stepx-kit";
        // launch.sh 由 install.sh 生成：负责 run.log 落盘 + 每 2s 镜像到上面的 log（App 可读，用来显示实时进度）。
        // 这里只发一条不含引号 / $() / 分号的短命令 —— 之前把整条后台脚本拼进 su -c，
        // 经过 adb shell → su → sh 三层字符串容易变形，实测「安装 GMS」的后台流程会静默卡死。
        return "setsid nohup sh " + d + "/launch.sh " + sub + " " + log.getAbsolutePath() + " >/dev/null 2>&1 </dev/null &";
    }
    /** 本次开机的 kit-run.log 若以 RESULT=OK 结束则标记 bootOk；返回日志内容（不属本次开机/不存在则 null）。 */
    static String checkKitRunLog(Context ctx) {
        File f = kitRunLog(ctx);
        if (f == null || !f.isFile()) return null;
        long bootMs = System.currentTimeMillis() - android.os.SystemClock.elapsedRealtime();
        if (f.lastModified() < bootMs) return null;
        String t = readFile(f.getAbsolutePath());
        if (t == null) return null;
        if (t.contains("RESULT=OK gms") || t.contains("RESULT=OK all")) markBootOk(ctx);
        return t;
    }

    static String readFile(String path) {
        try (java.io.BufferedReader r = new java.io.BufferedReader(new java.io.FileReader(path))) {
            StringBuilder sb = new StringBuilder(); String s; while ((s = r.readLine()) != null) sb.append(s).append('\n');
            return sb.toString();
        } catch (Exception e) { return null; }
    }

    // ---------------- 本次开机成功标记（没有 su / 连接时也能把状态显示对） ----------------
    private static String bootId(Context ctx) {
        try (java.io.BufferedReader r = new java.io.BufferedReader(new java.io.FileReader("/proc/sys/kernel/random/boot_id"))) { return r.readLine(); }
        catch (Exception e) { return "?"; }
    }
    /** 开机自启 / 一键完成 成功挂上 GMS 后调用。 */
    static void markBootOk(Context ctx) {
        ctx.getSharedPreferences("kit", Context.MODE_PRIVATE).edit().putString("ok_boot_id", bootId(ctx)).apply();
    }
    /** 「获取临时 root」成功（或检测到已有 root）后调用。 */
    static void markRootOk(Context ctx) {
        ctx.getSharedPreferences("kit", Context.MODE_PRIVATE).edit().putString("root_boot_id", bootId(ctx)).apply();
    }
    static boolean bootRootOk(Context ctx) {
        return bootId(ctx).equals(ctx.getSharedPreferences("kit", Context.MODE_PRIVATE).getString("root_boot_id", ""));
    }
    static boolean bootOk(Context ctx) {
        return bootId(ctx).equals(ctx.getSharedPreferences("kit", Context.MODE_PRIVATE).getString("ok_boot_id", ""));
    }
    static boolean bootUnknown(Context ctx) { return !bootOk(ctx); }

    /** 第一次拿到 root 后自动开启本机 adb 回环（persist.adb.tcp.port），下次开机就不需要电脑/Shizuku 了。不在当前重启 adbd。 */
    static final String ENSURE_PORT_CMD = "[ -n \"$(getprop persist.adb.tcp.port)\" ] || setprop persist.adb.tcp.port 5555; getprop persist.adb.tcp.port";

    static void copy(File a, File b) throws IOException {
        try (InputStream in = new FileInputStream(a); OutputStream ou = new FileOutputStream(b)) {
            byte[] buf = new byte[1 << 16]; int n; while ((n = in.read(buf)) > 0) ou.write(buf, 0, n);
        }
    }
    static void copyDir(File src, File dst) throws IOException {
        File[] fs = src.listFiles(); if (fs == null) return;
        for (File f : fs) {
            File d = new File(dst, f.getName());
            if (f.isDirectory()) { if (!d.isDirectory() && !d.mkdirs()) throw new IOException("mkdir " + d); copyDir(f, d); continue; }
            if (d.isFile() && d.length() == f.length()) continue;
            copy(f, d);
        }
    }
}
