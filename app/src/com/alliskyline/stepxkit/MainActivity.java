package com.alliskyline.stepxkit;

import android.app.Activity;
import android.app.PendingIntent;
import android.content.BroadcastReceiver;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.ServiceConnection;
import android.content.SharedPreferences;
import android.content.pm.PackageInstaller;
import android.content.pm.PackageManager;
import android.content.res.AssetManager;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.net.Uri;
import android.os.Bundle;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.provider.Settings;
import android.view.View;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import android.widget.Toast;

import java.io.BufferedReader;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.FileReader;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.TreeMap;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;

import rikka.shizuku.Shizuku;

/**
 * StepX Kit —— StepX PZ261A 临时 root + 原生 GMS（framework-only，无 AndroidX）
 *
 * 一键流程：释放资源 → 安装 SukiSU Nova（空白机）→ 点火（Shizuku/shell 域，或电脑 adb 已点火）→ 安装套件 + GMS
 */
public class MainActivity extends Activity {
    private static final String MGR = "com.sukisu.nova", SHIZUKU = "moe.shizuku.priviledged.api";
    private static final int BG = 0xFF101418, CARD = 0xFF1A2028, FG = 0xFFE6EDF3, DIM = 0xFF8B98A5, GREEN = 0xFF22C55E, RED = 0xFFEF4444, BLUE = 0xFF3B82F6;
    private TextView statusLine, hintView, stepsView, logView;
    private LinearLayout logCard;
    private final Handler ui = new Handler(Looper.getMainLooper());
    private volatile boolean busy = false;
    private String suPath = "su";
    private IStepXShell shellSvc;
    private boolean shizukuPermissionAsked;
    private final StringBuilder log = new StringBuilder();

    // ==================== UI ====================
    @Override protected void onCreate(Bundle b) {
        super.onCreate(b);
        ScrollView scroll = new ScrollView(this);
        scroll.setBackgroundColor(BG);
        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setPadding(28, 40, 28, 40);
        scroll.addView(root);
        setContentView(scroll);

        root.addView(text("StepX Kit", 26, FG, true));
        root.addView(text("StepX PZ261A · 临时 root + 原生 GMS", 12, DIM, false));
        TextView st = text("● 检查中…", 14, FG, false);
        st.setPadding(18, 14, 18, 14);
        root.addView(st);
        statusLine = st;
        hintView = text("", 13, DIM, false);
        hintView.setPadding(4, 12, 4, 12);
        root.addView(hintView);

        Button big = btn("⚡  一键完成", 17, v -> runAll());
        big.setPadding(6, 26, 6, 26);
        root.addView(big);
        root.addView(text("释放资源 → 安装 SukiSU Nova → 点火 → 安装套件 + GMS", 11, DIM, false));
        stepsView = text("", 13, FG, false);
        root.addView(card(stepsView));

        root.addView(card(row(
            btn("只做 GMS（已有 root）", 12, v -> installKitThenGms()),
            btn("诊断", 12, v -> diag()),
            btn("卸载", 12, v -> { setBusy(true); new Thread(() -> { execRoot("sh /data/local/tmp/stepx-kit/kit.sh uninstall", "卸载", 120); setBusy(false); refresh(); }).start(); }))));

        Button logBtn = btn("▸ 日志", 12, v -> { logCard.setVisibility(logCard.getVisibility() == View.VISIBLE ? View.GONE : View.VISIBLE); ((Button) v).setText(logCard.getVisibility() == View.VISIBLE ? "▾ 日志" : "▸ 日志"); });
        root.addView(logBtn);
        logView = text("", 11, 0xFFB5C2CF, false);
        logView.setTypeface(Typeface.MONOSPACE);
        logView.setTextIsSelectable(true);
        logCard = card(logView);
        logCard.setVisibility(View.GONE);
        root.addView(logCard);

        appendLog("StepX Kit 启动\n");
        refresh();
    }

    private TextView text(String s, int sp, int color, boolean bold) {
        TextView t = new TextView(this);
        t.setText(s); t.setTextSize(sp); t.setTextColor(color);
        if (bold) t.setTypeface(Typeface.DEFAULT, Typeface.BOLD);
        t.setPadding(0, 6, 0, 6);
        return t;
    }
    private LinearLayout card(View child) {
        LinearLayout c = new LinearLayout(this);
        c.setOrientation(LinearLayout.VERTICAL);
        c.setPadding(18, 12, 18, 12);
        GradientDrawable d = new GradientDrawable();
        d.setColor(CARD); d.setCornerRadius(16); d.setStroke(1, 0xFF2A323C);
        c.setBackground(d);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-1, -2);
        lp.topMargin = 16;
        c.setLayoutParams(lp);
        if (child != null) c.addView(child);
        return c;
    }
    private LinearLayout row(View... views) {
        LinearLayout r = new LinearLayout(this);
        r.setOrientation(LinearLayout.HORIZONTAL);
        for (View v : views) { LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, -2, 1f); lp.rightMargin = 10; r.addView(v, lp); }
        return r;
    }
    private Button btn(String label, int sp, View.OnClickListener l) {
        Button b = new Button(this);
        b.setText(label); b.setTextSize(sp); b.setAllCaps(false);
        b.setTextColor(FG); b.setMinHeight(0); b.setMinimumHeight(0); b.setPadding(6, 16, 6, 16);
        GradientDrawable d = new GradientDrawable();
        d.setColor(0xFF243040); d.setCornerRadius(14);
        b.setBackground(d);
        b.setOnClickListener(x -> { if (busy) toast("上一个任务还在跑"); else l.onClick(x); });
        return b;
    }
    private void toast(String s) { Toast.makeText(this, s, Toast.LENGTH_SHORT).show(); }
    private void appendLog(String s) { ui.post(() -> { log.append(s); logView.append(s); }); }
    private void setStatus(CharSequence s) { ui.post(() -> statusLine.setText(s)); }
    private void setHint(CharSequence s) { ui.post(() -> hintView.setText(s)); }
    private void setSteps(CharSequence s) { ui.post(() -> stepsView.setText(s)); }
    private void setBusy(boolean b) { busy = b; ui.post(() -> setTitle(b ? "StepX Kit · 运行中…" : "StepX Kit")); }
    private SharedPreferences prefs() { return getSharedPreferences("kit", MODE_PRIVATE); }

    // ==================== 一键流程 ====================
    private void runAll() {
        setBusy(true);
        new Thread(() -> {
            final StringBuilder st = new StringBuilder();
            step(st, 1, "⏳");
            if (!extractAssets()) { step(st, 1, "❌"); fail("资源释放失败"); return; }
            step(st, 1, "✅");

            // 2. 管理器
            step(st, 2, "⏳");
            if (appInstalled(MGR)) { step(st, 2, "✅ 已安装"); }
            else if (installManager()) { step(st, 2, "✅"); }
            else { step(st, 2, "⏸"); fail("请先完成 SukiSU Nova 的安装（系统安装器 / Shizuku），然后再按「一键完成」"); return; }

            // 3. root
            step(st, 3, "⏳");
            String rc = rootCheck();
            if (!rc.contains("已 root")) {
                if (!Shizuku.pingBinder()) { step(st, 3, "⏸"); fail("还没有 root：请启动 Shizuku（开发者选项 → 无线调试 → Shizuku 里点启动），或用电脑 adb 点火；然后再按「一键完成」"); openShizuku(); return; }
                String out = igniteViaShizukuSync();
                if (!out.contains("RESULT=OK")) { step(st, 3, out.contains("NEED_REBOOT") ? "❌ 需重启" : "❌"); fail(out.contains("NEED_REBOOT") ? "点火已用过一次，请重启手机后再按「一键完成」" : "点火失败（正常现象，成功率不是 100%）：请重启手机，开机后再按「一键完成」"); return; }
                rc = rootCheck();
            }
            step(st, 3, "✅ " + rc.replace("已 root ✅", "root"));

            // 4. kit + GMS
            step(st, 4, "⏳");
            if (!execRoot("sh " + kitDir() + "/install.sh " + kitDir(), "安装套件", 300)) { step(st, 4, "❌"); fail("安装套件失败，看日志"); return; }
            if (!execRoot("sh /data/local/tmp/stepx-kit/kit.sh gms", "一键 GMS", 600)) { step(st, 4, "❌"); fail("GMS 步骤失败，看日志"); return; }
            step(st, 4, "✅ GMS 已就绪");
            setHint("完成 ✅  Play 商店 / Google 服务已是系统 priv-app。若 Play 提示 Something went wrong，是代理 DNS 问题（见 README）。");
            setBusy(false);
            refresh();
        }).start();
    }
    private void step(StringBuilder st, int n, String mark) {
        String[] names = {"① 释放资源", "② 安装 SukiSU Nova（管理器）", "③ 点火取得临时 root", "④ 安装套件 + 挂载 GMS"};
        st.append(names[n - 1]).append("  ").append(mark).append("\n");
        setSteps(st.toString());
    }
    private void fail(String why) { setHint("⏸ " + why); appendLog("\n== 中止：" + why + " ==\n"); setBusy(false); refresh(); }

    private void installKitThenGms() {
        setBusy(true);
        new Thread(() -> {
            boolean ok = extractAssets() && execRoot("sh " + kitDir() + "/install.sh " + kitDir(), "安装套件", 300) && execRoot("sh /data/local/tmp/stepx-kit/kit.sh gms", "一键 GMS", 600);
            setHint(ok ? "完成 ✅ GMS 已就绪" : "❌ 失败，看日志");
            setBusy(false); refresh();
        }).start();
    }

    // ==================== 管理器安装 ====================
    private boolean appInstalled(String pkg) { try { getPackageManager().getPackageInfo(pkg, 0); return true; } catch (Exception e) { return false; } }

    /** 优先 Shizuku(shell) 静默 pm install；否则走系统 PackageInstaller（需要“允许安装未知应用”）。返回是否已装好。 */
    private boolean installManager() {
        File apk = new File(kitDir(), "manager/sukisu-nova.apk");
        if (!apk.isFile()) { appendLog("安装包里没有 sukisu-nova.apk\n"); return false; }
        File ext = getExternalFilesDir("manager");
        File dst;
        try { if (ext != null && !ext.isDirectory() && !ext.mkdirs()) throw new IOException("mkdir"); dst = new File(ext, "sukisu-nova.apk"); copy(apk, dst); }
        catch (Exception e) { appendLog("复制管理器失败：" + e + "\n"); return false; }
        if (Shizuku.pingBinder() && Shizuku.checkSelfPermission() == PackageManager.PERMISSION_GRANTED) {
            String out = runShizukuSync(new String[]{"pm", "install", "-r", "-g", dst.getAbsolutePath()}, 120);
            appendLog(out);
            if (appInstalled(MGR)) return true;
        }
        // 系统安装器（用户点“安装”）
        if (!getPackageManager().canRequestPackageInstalls()) {
            try { startActivity(new Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:" + getPackageName()))); } catch (Exception ignored) {}
            toast("请允许 StepX Kit 安装应用，回来再按「一键完成」");
            return false;
        }
        installBySystem(dst);
        toast("请在系统安装器里点“安装”，装完再按「一键完成」");
        return false;
    }
    private void installBySystem(File apk) {
        try {
            PackageInstaller pi = getPackageManager().getPackageInstaller();
            PackageInstaller.SessionParams p = new PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL);
            int sid = pi.createSession(p);
            PackageInstaller.Session s = pi.openSession(sid);
            try (InputStream in = new FileInputStream(apk); OutputStream out = s.openWrite("apk", 0, apk.length())) { byte[] buf = new byte[1 << 16]; int n; while ((n = in.read(buf)) > 0) out.write(buf, 0, n); }
            IntentFilter f = new IntentFilter("com.alliskyline.stepxkit.INSTALL_STATUS");
            registerReceiver(new BroadcastReceiver() { @Override public void onReceive(Context c, Intent i) {
                if (i.getIntExtra(PackageInstaller.EXTRA_SESSION_ID, -1) != sid) return;
                String msg = i.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE);
                appendLog("安装器：status=" + i.getIntExtra(PackageInstaller.EXTRA_STATUS, 0) + " " + msg + "\n");
            }}, f, RECEIVER_NOT_EXPORTED);
            PendingIntent pending = PendingIntent.getBroadcast(this, sid, new Intent("com.alliskyline.stepxkit.INSTALL_STATUS").setPackage(getPackageName()).putExtra(PackageInstaller.EXTRA_SESSION_ID, sid), PendingIntent.FLAG_MUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
            s.commit(pending.getIntentSender());
        } catch (Exception e) { appendLog("系统安装器失败：" + e + "\n"); }
    }

    // ==================== root / Shizuku ====================
    private String rootCheck() {
        String last = "";
        for (String su : new String[]{"su", "/system/bin/su", "/data/adb/ksu/bin/su"}) {
            try {
                Process p = new ProcessBuilder(su, "-c", "id").redirectErrorStream(true).start();
                String o = readAll(p.getInputStream()); p.waitFor();
                if (o.contains("uid=0")) { suPath = su; return "已 root ✅ (" + su + ")"; }
                last = o.trim().replace("\n", " ");
            } catch (Exception e) { last = e.getClass().getSimpleName(); }
        }
        return "App 无 su（" + last + "）";
    }
    /** 以 root 执行：App 自身 su，或经 Shizuku → shell → su。 */
    private boolean execRoot(String cmd, String what, int timeoutSec) {
        appendLog("\n$ su -c " + cmd + "\n");
        boolean ok;
        if (rootCheck().contains("已 root")) {
            List<String> lines = new ArrayList<>();
            int rc = exec(new String[]{suPath, "-c", cmd}, null, null, s -> appendLog(s + "\n"));
            ok = rc == 0;
        } else if (Shizuku.pingBinder() && Shizuku.checkSelfPermission() == PackageManager.PERMISSION_GRANTED) {
            appendLog("(经 Shizuku → shell → su)\n");
            String out = runShizukuSync(new String[]{"su", "-c", cmd}, timeoutSec);
            ok = out.contains("== rc=0 ==");
        } else { appendLog("需要 root：请在 SukiSU Nova 给「StepX Kit」授权，或用 Shizuku。\n"); return false; }
        appendLog("== " + what + (ok ? " rc=0 ✅" : " ❌") + "\n");
        return ok;
    }

    private String igniteViaShizukuSync() {
        File ext = getExternalFilesDir("oneroot");
        try {
            if (ext != null && !ext.isDirectory() && !ext.mkdirs()) throw new IOException("mkdir");
            copyDir(new File(kitDir(), "oneroot"), ext);
            String lib = getApplicationInfo().nativeLibraryDir + "/libstepx_exp.so";
            String fire = "#!/system/bin/sh\n"
                + "SRC=\"" + ext.getAbsolutePath() + "\"\n"
                + "D=/data/local/tmp/oneroot; mkdir -p $D /sdcard/Download/DSH-Go\n"
                + "cp -f $SRC/*.sh $SRC/ko-syms-*.txt $SRC/profile.*.json $D/ 2>/dev/null\n"
                + "cp -f \"" + lib + "\" $D/exp && chmod 755 $D/exp\n"
                + "cd $D && MODE=real_cred SPRAY_BACK=uhid sh $D/one.sh\n";
            try (OutputStream ou = new FileOutputStream(new File(ext, "fire.sh"))) { ou.write(fire.getBytes("UTF-8")); }
        } catch (Exception e) { return "prepare failed: " + e; }
        appendLog("\n$ [Shizuku/shell] sh fire.sh   ← 点火期间不要碰屏幕，最长 3 分钟\n");
        return runShizukuSync(new String[]{"/system/bin/sh", new File(ext, "fire.sh").getAbsolutePath()}, 300);
    }

    private String runShizukuSync(String[] cmd, int timeoutSec) {
        final String[] out = {null};
        CountDownLatch done = new CountDownLatch(1);
        Thread t = new Thread(() -> runViaShizuku(cmd, null, null, timeoutSec, o -> { out[0] = o; done.countDown(); }));
        t.start();
        try { done.await(timeoutSec + 30, TimeUnit.SECONDS); } catch (InterruptedException ignored) {}
        if (out[0] == null) out[0] = "Shizuku 未就绪";
        appendLog(out[0]);
        return out[0];
    }
    private void runViaShizuku(String[] cmd, String[] env, String dir, int timeoutSec, final java.util.function.Consumer<String> cb) {
        if (!Shizuku.pingBinder()) { cb.accept("Shizuku 未运行\n"); return; }
        Runnable go = () -> {
            if (shellSvc != null) { cb.accept(safeRun(cmd, env, dir, timeoutSec)); return; }
            ServiceConnection conn = new ServiceConnection() {
                @Override public void onServiceConnected(ComponentName n, IBinder b) { shellSvc = IStepXShell.Stub.asInterface(b); cb.accept(safeRun(cmd, env, dir, timeoutSec)); }
                @Override public void onServiceDisconnected(ComponentName n) { shellSvc = null; }
                @Override public void onBindingDied(ComponentName n) { shellSvc = null; }
            };
            Shizuku.bindUserService(new Shizuku.UserServiceArgs(new ComponentName(MainActivity.this, ShellService.class.getName())).daemon(false).processNameSuffix("stepx").version(1), conn);
        };
        if (Shizuku.checkSelfPermission() == PackageManager.PERMISSION_GRANTED) { go.run(); return; }
        if (shizukuPermissionAsked) { cb.accept("Shizuku 权限被拒绝\n"); return; }
        shizukuPermissionAsked = true;
        ui.post(() -> Shizuku.addRequestPermissionResultListener((code, grant) -> { if (grant == PackageManager.PERMISSION_GRANTED) new Thread(go).start(); else cb.accept("Shizuku 权限被拒绝\n"); }));
        ui.post(() -> Shizuku.requestPermission(1001));
    }
    private String safeRun(String[] cmd, String[] env, String dir, int t) {
        try { return shellSvc.run(cmd, env, dir, t); } catch (android.os.RemoteException e) { return "shell service died: " + e; }
    }
    private void openShizuku() { Intent i = getPackageManager().getLaunchIntentForPackage(SHIZUKU); if (i != null) startActivity(i); }

    // ==================== 进程 / 工具 ====================
    private interface LineSink { void line(String s); }
    private static int exec(String[] argv, Map<String, String> env, File cwd, LineSink out) {
        try {
            ProcessBuilder pb = new ProcessBuilder(argv); pb.redirectErrorStream(true);
            if (env != null) pb.environment().putAll(env);
            if (cwd != null) pb.directory(cwd);
            Process p = pb.start();
            Thread t = new Thread(() -> { try (BufferedReader r = new BufferedReader(new InputStreamReader(p.getInputStream()))) { String s; while ((s = r.readLine()) != null) if (out != null) out.line(s); } catch (IOException ignored) {} });
            t.start(); int rc = p.waitFor(); t.join(2000); return rc;
        } catch (Exception e) { if (out != null) out.line("exec error: " + e); return -1; }
    }
    private static String capture(String... argv) {
        try { Process p = new ProcessBuilder(argv).redirectErrorStream(true).start(); String o = readAll(p.getInputStream()); p.waitFor(); return o; } catch (Exception e) { return ""; }
    }
    private static String readAll(InputStream in) throws IOException { ByteArrayOutputStream bo = new ByteArrayOutputStream(); byte[] buf = new byte[8192]; int n; while ((n = in.read(buf)) > 0) bo.write(buf, 0, n); return bo.toString("UTF-8"); }
    private static String readFile(String p) { try (BufferedReader r = new BufferedReader(new FileReader(p))) { return r.readLine(); } catch (Exception e) { return "?"; } }
    private static void copy(File a, File b) throws IOException { try (InputStream in = new FileInputStream(a); OutputStream ou = new FileOutputStream(b)) { byte[] buf = new byte[1 << 16]; int n; while ((n = in.read(buf)) > 0) ou.write(buf, 0, n); } }
    private static void copyDir(File src, File dst) throws IOException {
        File[] fs = src.listFiles(); if (fs == null) return;
        for (File f : fs) { File d = new File(dst, f.getName()); if (f.isDirectory()) { if (!d.isDirectory() && !d.mkdirs()) throw new IOException("mkdir " + d); copyDir(f, d); continue; } if (d.isFile() && d.length() == f.length()) continue; copy(f, d); }
    }

    // ==================== assets ====================
    private File kitDir() { return new File(getFilesDir(), "kit"); }
    private boolean extractAssets() {
        File marker = new File(getFilesDir(), ".assets_v" + version());
        if (marker.exists() && kitDir().isDirectory()) return true;
        appendLog("释放资源（GMS 约 290 MB）…\n");
        setHint("首次启动：正在释放资源，请勿退出…");
        try { copyAssets("kit"); copyAssets("gms"); copyAssets("oneroot"); copyAssets("manager"); marker.createNewFile(); appendLog("资源释放完成 ✅\n"); return true; }
        catch (Exception e) { appendLog("资源释放失败：" + e + "\n"); return false; }
    }
    private void copyAssets(String top) throws IOException {
        AssetManager am = getAssets(); List<String> files = new ArrayList<>(); listAssets(am, top, files);
        for (String rel : files) {
            File dst = new File(kitDir(), rel); File parent = dst.getParentFile();
            if (parent != null && !parent.isDirectory() && !parent.mkdirs()) throw new IOException("mkdir " + parent);
            if (dst.isFile() && dst.length() > 0) continue;
            try (InputStream in = am.open(rel); OutputStream ou = new FileOutputStream(dst)) { byte[] buf = new byte[1 << 16]; int n; while ((n = in.read(buf)) > 0) ou.write(buf, 0, n); }
        }
    }
    private static void listAssets(AssetManager am, String path, List<String> out) throws IOException {
        String[] names = am.list(path); if (names == null || names.length == 0) { out.add(path); return; }
        for (String n : names) listAssets(am, path + "/" + n, out);
    }
    private int version() { try { return getPackageManager().getPackageInfo(getPackageName(), 0).versionCode; } catch (Exception e) { return 1; } }

    // ==================== 诊断 / 状态 ====================
    private void diag() {
        StringBuilder sb = new StringBuilder("\n== 诊断 ==\n");
        sb.append("selinux: ").append(readFile("/proc/self/attr/current")).append("\n");
        sb.append("su: ").append(rootCheck()).append("\n");
        sb.append("shizuku: binder=").append(Shizuku.pingBinder()).append(" perm=").append(Shizuku.checkSelfPermission() == PackageManager.PERMISSION_GRANTED).append("\n");
        sb.append("manager: ").append(appInstalled(MGR)).append("\n");
        try { new FileOutputStream("/dev/uhid").close(); sb.append("/dev/uhid: 可写 ✅\n"); } catch (Exception e) { sb.append("/dev/uhid: ").append(e.getClass().getSimpleName()).append("（App 域不可访问 → 点火必须用 Shizuku 或电脑 adb）\n"); }
        sb.append("\n").append(capture("/system/bin/sh", "-c", "sh /data/local/tmp/stepx-kit/kit.sh status 2>&1 || true"));
        appendLog(sb.toString());
        logCard.setVisibility(View.VISIBLE);
    }

    private void refresh() {
        new Thread(() -> {
            String rc = rootCheck();
            String raw = "";
            if (rc.contains("已 root")) raw = capture(suPath, "-c", "sh /data/local/tmp/stepx-kit/kit.sh status");
            else if (Shizuku.pingBinder() && Shizuku.checkSelfPermission() == PackageManager.PERMISSION_GRANTED) raw = runShizukuSync(new String[]{"su", "-c", "sh /data/local/tmp/stepx-kit/kit.sh status"}, 60);
            boolean root = rc.contains("已 root") || (raw != null && raw.contains("uid=0") && raw.contains("kit_dir"));
            Map<String, String> m = new TreeMap<>();
            if (raw != null) for (String line : raw.split("\n")) { int i = line.indexOf('='); if (i > 0 && !line.startsWith("20") && !line.contains("Shizuku")) m.put(line.substring(0, i), line.substring(i + 1)); }
            String[] mounts = {"mount_product_priv-app", "mount_product_etc_permissions", "mount_product_etc_sysconfig", "mount_product_etc_default-permissions", "mount_system_ext_priv-app", "mount_system_ext_etc_permissions"};
            int yes = 0; for (String k : mounts) if ("yes".equals(m.get(k))) yes++;
            boolean gms = yes == mounts.length && m.getOrDefault("pkg_com.google.android.gms", "").contains("/product/priv-app/");
            final String s = (root ? "● root  有" : "● root  无") + "      " + (gms ? "● GMS  已就绪" : "● GMS  未就绪") + (m.containsKey("gms_procs") ? "  (" + m.get("gms_procs") + " 进程)" : "");
            setStatus(s);
            statusLine.setTextColor(root && gms ? GREEN : root ? 0xFFF59E0B : RED);
            String hint;
            if (!appInstalled(MGR)) hint = "下一步：点「一键完成」安装 SukiSU Nova 管理器。";
            else if (!root) hint = Shizuku.pingBinder() ? "下一步：点「一键完成」点火（经 Shizuku，不要碰屏幕）。" : "下一步：先启动 Shizuku（开发者选项 → 无线调试 → Shizuku 点启动），或用电脑 adb 点火；然后点「一键完成」。";
            else if (!gms) hint = "已有 root：点「一键完成」挂载 GMS（约 1 分钟，手机会重启界面一次）。";
            else hint = "一切就绪 ✅ 每次开机后：启动 Shizuku → 点「一键完成」即可恢复（或电脑插线自动）。";
            setHint(hint);
        }).start();
    }
}
