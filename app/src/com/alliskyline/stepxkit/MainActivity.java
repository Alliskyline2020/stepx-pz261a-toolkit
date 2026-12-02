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

        // 两个独立入口：只要临时 root 的人不必装 GMS
        Button bRoot = btn("🔑  获取临时 root", 15, v -> doRoot());
        Button bGms = btn("📦  安装 GMS", 15, v -> doGms());
        bRoot.setPadding(6, 22, 6, 22); bGms.setPadding(6, 22, 6, 22);
        root.addView(row(bRoot, bGms));
        root.addView(text("左：释放资源 → 安装 SukiSU Nova → 点火（会弹一次授权）。右：需要已有 root → 安装套件 → 挂载 Google 三件套 → 重启界面（约 1 分钟，弹一次授权）", 11, DIM, false));
        stepsView = text("", 13, FG, false);
        root.addView(card(stepsView));

        root.addView(card(row(
            btn("诊断", 12, v -> diag()),
            btn("卸载", 12, v -> { if (Loopback.flowBusy()) { toast("「" + Loopback.flowOwner() + "」正在后台运行，等它结束再试"); return; } Loopback.flowTryStart("卸载"); setBusy(true); new Thread(() -> { try { execRoot("sh /data/local/tmp/stepx-kit/kit.sh uninstall", "卸载", 120); } finally { Loopback.flowDone(); } setBusy(false); refresh(); }).start(); }))));

        Button logBtn = btn("▸ 日志", 12, v -> { logCard.setVisibility(logCard.getVisibility() == View.VISIBLE ? View.GONE : View.VISIBLE); ((Button) v).setText(logCard.getVisibility() == View.VISIBLE ? "▾ 日志" : "▸ 日志"); });
        root.addView(logBtn);
        logView = text("", 11, 0xFFB5C2CF, false);
        logView.setTypeface(Typeface.MONOSPACE);
        logView.setTextIsSelectable(true);
        logCard = card(logView);
        logCard.setVisibility(View.GONE);
        root.addView(logCard);

        appendLog("StepX Kit 启动\n");
        AutoJob.schedule(this);   // 持久化 job：BOOT_COMPLETED 被 StepOS 自启动管理拦截时的兜底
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
    private void appendLog(String s) {
        String line = new java.text.SimpleDateFormat("MM-dd HH:mm:ss ", java.util.Locale.US).format(new java.util.Date()) + s;
        if (!line.endsWith("\n")) line += "\n";
        Loopback.fileLog(this, line);
        ui.post(() -> { log.append(s); logView.append(s); });
    }
    private void setStatus(CharSequence s) { ui.post(() -> statusLine.setText(s)); }
    private void setHint(CharSequence s) { ui.post(() -> hintView.setText(s)); }
    private void setSteps(CharSequence s) { ui.post(() -> stepsView.setText(s)); }
    private void setBusy(boolean b) { busy = b; ui.post(() -> setTitle(b ? "StepX Kit · 运行中…" : "StepX Kit")); }
    private SharedPreferences prefs() { return getSharedPreferences("kit", MODE_PRIVATE); }

    // ==================== 两个独立流程 ====================
    private String[] stepNames = new String[0];
    private String[] stepMarks = new String[0];
    private void beginSteps(String[] names) { stepNames = names; stepMarks = new String[names.length]; setSteps(""); }
    /** 每步只占一行，状态原地更新（⏳ → ✅ / ❌ / ⏸） */
    private void step(int n, String mark) {
        stepMarks[n - 1] = mark;
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < stepNames.length; i++) if (stepMarks[i] != null) sb.append(stepNames[i]).append("  ").append(stepMarks[i]).append('\n');
        setSteps(sb.toString());
    }

    /** 获取临时 root：释放资源 → 安装 SukiSU Nova（管理器）→ 已有 root 则跳过，否则点火 */
    private void doRoot() {
        if (Loopback.flowBusy()) { toast("「" + Loopback.flowOwner() + "」正在后台运行，等它结束再试"); return; }
        Loopback.flowTryStart("获取root"); setBusy(true);
        new Thread(() -> { try { doRootBody(); } finally { Loopback.flowDone(); } }).start();
    }
    private void doRootBody() {
        beginSteps(new String[]{"① 释放资源", "② 安装 SukiSU Nova（管理器）", "③ 点火取得临时 root"});
        step(1, "⏳");
        if (!extractAssets()) { step(1, "❌"); fail("资源释放失败"); return; }
        step(1, "✅");
        step(2, "⏳");
        if (appInstalled(MGR)) step(2, "✅ 已安装");
        else if (installManager()) step(2, "✅");
        else { step(2, "⏸"); fail("请先完成 SukiSU Nova 的安装（系统安装器 / 本机 adb 回环），然后再按「获取临时 root」"); return; }
        // root：先看 App 自己的 su，再看 shell→su（本机 adb 回环 / Shizuku；这一步会建连接、弹一次授权），都没有才点火
        //（本次开机只能点一次火，已有 root 时不能再点）
        step(3, "⏳");
        String rc = rootCheck();
        if (!rc.contains("已 root") && (Loopback.configured() || Shizuku.pingBinder()) && execRootCapture("id").contains("uid=0")) rc = "已 root ✅ (shell→su)";
        if (!rc.contains("已 root")) {
            if (!Loopback.configured() && !Shizuku.pingBinder()) {
                // 新机器第一次：还没有 shell 域来源。把 fire.sh 准备好，告诉用户用电脑跑一次（拿到 root 后 App 会自动开启本机回环，以后不用电脑）
                String fire = "";
                try { fire = Loopback.prepareFireScript(this).getAbsolutePath(); } catch (Exception ignored) {}
                step(3, "⏸");
                if (!fire.isEmpty()) {
                    appendLog("\n新机器首次需要电脑（或 Shizuku）提供一次 shell：\n  adb shell sh " + fire + "\n跑完后回到这里按「获取临时 root」。\n");
                    fail("首次使用：用电脑执行一次  adb shell sh " + fire + "  （或启动 Shizuku 后再按本按钮）。只需这一次，之后手机自己就能点火");
                } else {
                    fail("还没有 root：本机 adb 回环不可用（" + Loopback.lastError + "）。请启动 Shizuku（开发者选项 → 无线调试），或用电脑 adb 点火；然后再按「获取临时 root」"); openShizuku();
                }
                return;
            }
            String out = ignite();
            if (!out.contains("RESULT=OK")) { step(3, out.contains("NEED_REBOOT") ? "❌ 需重启" : "❌"); fail(out.contains("NEED_REBOOT") ? "点火已用过一次，请重启手机后再按「获取临时 root」" : "点火失败（正常现象，成功率不是 100%）：请重启手机，开机后再按「获取临时 root」"); return; }
            rc = execRootCapture("id").contains("uid=0") ? "已 root ✅ (shell→su)" : "App 无 su";
        }
        Loopback.markRootOk(this);
        // 新机器：第一次有 root 就把本机 adb 回环打开，以后开机不再需要电脑 / Shizuku
        String port = execRootCapture(Loopback.ENSURE_PORT_CMD);
        appendLog("本机 adb 回环端口: " + port.trim() + "\n");
        step(3, "✅ " + rc.replace("已 root ✅", "root") + (port.contains("5555") ? "（已开启本机 adb 回环，以后开机不用电脑/Shizuku）" : ""));
        setHint("临时 root 已就绪 ✅ 重启后会丢失，再按一次即可。需要 Google 服务就按「安装 GMS」。");
        setBusy(false); refresh();
    }

    /** 安装 GMS：需要已有 root → 安装套件 → 挂载三件套 → 重启界面（已挂载则跳过） */
    private void doGms() {
        if (Loopback.flowBusy()) { toast("「" + Loopback.flowOwner() + "」正在后台运行，等它结束再试"); return; }
        Loopback.flowTryStart("安装GMS"); setBusy(true);
        new Thread(() -> { try { doGmsBody(); } finally { Loopback.flowDone(); } }).start();
    }
    private void doGmsBody() {
        beginSteps(new String[]{"① 检查 root", "② 安装套件", "③ 挂载 GMS / 重启界面"});
        step(1, "⏳");
        if (!extractAssets()) { step(1, "❌"); fail("资源释放失败"); return; }
        setHint("若弹出「允许 USB 调试？」请点允许（本 ROM 每条新连接弹一次，之后不再弹）");
        String rc = rootCheck();
        if (!rc.contains("已 root") && (Loopback.configured() || Shizuku.pingBinder()) && execRootCapture("id").contains("uid=0")) rc = "已 root ✅ (shell→su)";
        if (!rc.contains("已 root")) { step(1, "⏸"); fail("还没有 root：先按「获取临时 root」" + ((!Loopback.configured() && !Shizuku.pingBinder()) ? "（本机 adb 回环不可用：" + Loopback.lastError + "；可启动 Shizuku 或用电脑 adb）" : "")); return; }
        Loopback.markRootOk(this);
        step(1, "✅ " + rc.replace("已 root ✅", "root"));
        if (execRootCapture("mountpoint -q /product/priv-app && echo MOUNTED").contains("MOUNTED")) {
            step(2, "✅ 本次开机已挂载"); step(3, "✅ 无需重做");
            if ("disabled".equals(gmsState())) {
                execRoot("for p in com.android.vending com.google.android.gms com.google.android.gsf; do pm enable $p; done", "重新启用三件套", 60);
                setHint("已修复：三件套之前被系统置为禁用，现在已启用，Play 商店图标应已出现。");
            } else setHint("GMS 本次开机已挂载 ✅ 无需重做");
            Loopback.markBootOk(this); setBusy(false); refresh(); return;
        }
        step(2, "⏳");
        File inst = new File(kitDir(), "install.sh");
        if (!inst.isFile()) { step(2, "❌ 资源缺失"); fail("安装包资源不完整（缺 " + inst + "）。请重装 APK 后再试"); return; }
        if (!execRoot("sh " + inst + " " + kitDir(), "安装套件", 300)) { step(2, "❌ 安装套件"); fail("安装套件失败，看日志"); return; }
        step(2, "✅");
        // 挂载 GMS 会重启界面（kill system_server），App 进程会一起被杀，所以 kit.sh 必须脱离本进程在后台跑
        step(3, "⏳ 已启动后台流程");
        String cmd = Loopback.kitDetachedCmd(this, "gms");
        if (cmd == null || !execRoot(cmd, "启动 GMS 挂载（后台）", 30)) { step(3, "❌ 启动失败"); fail("GMS 流程启动失败，看日志"); return; }
        setHint("后台流程已启动（挂载 → 重启界面）。下面显示实时进度；界面重启时本 App 会自动退出，约 1 分钟后重新打开即可。");
        // 实时进度：launch.sh 每 2s 把 run.log 镜像到 App 可读的 kit-run.log
        String last = "";
        for (int i = 0; i < 90; i++) {
            try { Thread.sleep(2000); } catch (InterruptedException ignored) {}
            String t = kitRunTail();
            if (t.isEmpty()) continue;
            String line = shortLine(lastLine(t));
            if (!line.isEmpty() && !line.equals(last)) { last = line; step(3, "⏳ " + line); setHint("GMS 流程：" + line); }
            if (t.contains("RESULT=OK")) {
                step(3, "✅ 完成：已挂载并重启界面（重新打开本 App 看状态）");
                setHint("GMS 已就绪 ✅ 若 Play 商店提示「此设备未获得 Play 保护机制认证」，见 README 的 GSF ID 注册步骤");
                Loopback.markBootOk(this); setBusy(false); refresh(); return;
            }
            if (t.contains("RESULT=FAIL")) { step(3, "❌ 失败"); fail("后台流程失败：" + last); return; }
            if (t.contains("restart_framework=start")) { step(3, "⏳ 正在重启界面（本 App 会退出）"); setHint("正在重启界面：本 App 会退出，约 30–60 秒后重新打开 StepX Kit 即可。"); }
        }
        step(3, "⏳ 后台仍在进行（结果见日志）");
        setHint("后台流程仍在跑，重新打开本 App 或展开日志了解结果。");
        setBusy(false);
    }
    private void fail(String why) { setHint("⏸ " + why); appendLog("\n== 中止：" + why + " ==\n"); setBusy(false); refresh(); }

    /** 读 kit-run.log 尾部 4KB（launch.sh 每 2s 镜像一次，用于显示实时进度）。 */
    private String kitRunTail() {
        File f = Loopback.kitRunLog(this);
        if (f == null || !f.isFile()) return "";
        try (java.io.RandomAccessFile raf = new java.io.RandomAccessFile(f, "r")) {
            long len = raf.length(); long from = Math.max(0, len - 4096);
            byte[] b = new byte[(int) (len - from)]; raf.seek(from); raf.readFully(b);
            return new String(b, "UTF-8");
        } catch (Exception e) { return ""; }
    }
    private static String lastLine(String s) {
        String[] ls = s.split("\n");
        for (int i = ls.length - 1; i >= 0; i--) if (!ls[i].trim().isEmpty()) return ls[i].trim();
        return "";
    }
    private static String shortLine(String s) { return s.length() > 60 ? s.substring(0, 60) + "…" : s; }

    /** 以 root 执行并返回输出（App 自身 su，或 shell→su）；失败返回 ""。 */
    private String execRootCapture(String cmd) {
        StringBuilder sb = new StringBuilder();
        if (rootCheck().contains("已 root")) { exec(new String[]{suPath, "-c", cmd}, null, null, sb::append); return sb.toString(); }
        String out = runShellSync(new String[]{"su", "-c", cmd}, 60);
        return out == null ? "" : out;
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
        if (Loopback.configured() || (Shizuku.pingBinder() && Shizuku.checkSelfPermission() == PackageManager.PERMISSION_GRANTED)) {
            String out = runShellSync(new String[]{"pm", "install", "-r", "-g", dst.getAbsolutePath()}, 120);
            appendLog(out);
            if (appInstalled(MGR)) return true;
        }
        // 系统安装器（用户点“安装”）
        if (!getPackageManager().canRequestPackageInstalls()) {
            try { startActivity(new Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:" + getPackageName()))); } catch (Exception ignored) {}
            toast("请允许 StepX Kit 安装应用，回来再按「获取临时 root」");
            return false;
        }
        installBySystem(dst);
        toast("请在系统安装器里点“安装”，装完再按「获取临时 root」");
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
        } else if (Loopback.configured() || (Shizuku.pingBinder() && Shizuku.checkSelfPermission() == PackageManager.PERMISSION_GRANTED)) {
            appendLog("(经 shell → su)\n");
            String out = runShellSync(new String[]{"su", "-c", cmd}, timeoutSec);
            ok = out.contains("== rc=0 ==");
        } else { appendLog("需要 root：请在 SukiSU Nova 给「StepX Kit」授权，或开启本机 adb 回环 / 启动 Shizuku。\n"); return false; }
        appendLog("== " + what + (ok ? " rc=0 ✅" : " ❌") + "\n");
        return ok;
    }

    /** 统一的 shell 通道：优先本机 adb 回环（不需要 Shizuku / 电脑），其次 Shizuku UserService。 */
    private String runShellSync(String[] cmd, int timeoutSec) {
        if (Loopback.configured()) {
            String out = Loopback.run(this, cmd, timeoutSec);
            if (out != null) { appendLog("(经本机 adb 回环 → shell)\n" + out); return out; }
        }
        if (!Shizuku.pingBinder()) { appendLog("shell 不可用：本机 adb 回环不可用（" + Loopback.lastError + "）；Shizuku 未运行\n"); return "shell unavailable"; }
        appendLog("(经 Shizuku → shell)\n");
        return runShizukuSync(cmd, timeoutSec);
    }

    /** 点火：把 oneroot 套件和 exp 放到位，以 shell 域运行 one.sh（MODE=real_cred SPRAY_BACK=uhid）。 */
    private String ignite() {
        File fire;
        try { fire = Loopback.prepareFireScript(this); } catch (Exception e) { return "prepare failed: " + e; }
        appendLog("\n$ [shell] sh fire.sh   ← 点火期间不要碰屏幕，最长 3 分钟\n");
        return runShellSync(new String[]{"/system/bin/sh", fire.getAbsolutePath()}, 300);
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
    private boolean extractAssets() { return Loopback.extractAssets(this, this::appendLog); }

    // ==================== 诊断 / 状态 ====================
    private void diag() {
        StringBuilder sb = new StringBuilder("\n== 诊断 ==\n");
        sb.append("selinux: ").append(readFile("/proc/self/attr/current")).append("\n");
        sb.append("su: ").append(rootCheck()).append("\n");
        sb.append("shizuku: binder=").append(Shizuku.pingBinder()).append(" perm=").append(Shizuku.checkSelfPermission() == PackageManager.PERMISSION_GRANTED).append("\n");
        sb.append("本机 adb 回环: 端口").append(Loopback.configured() ? "已开" : "未开").append(Loopback.connected() ? "，连接已建立（本 ROM 每条新 TCP 连接弹一次授权）" : "，尚未连接（下次执行命令时会弹一次授权）").append(Loopback.lastError.isEmpty() ? "" : "；最近错误: " + Loopback.lastError).append("\n");
        sb.append("adb 公钥: ").append(readFile(AdbClient.keyFile(getFilesDir()).getPath() + ".pub")).append("\n");
        sb.append("manager: ").append(appInstalled(MGR)).append("\n");
        try { new FileOutputStream("/dev/uhid").close(); sb.append("/dev/uhid: 可写 ✅\n"); } catch (Exception e) { sb.append("/dev/uhid: ").append(e.getClass().getSimpleName()).append("（App 域不可访问 → 点火必须用 Shizuku 或电脑 adb）\n"); }
        sb.append("\n").append(capture("/system/bin/sh", "-c", "sh /data/local/tmp/stepx-kit/kit.sh status 2>&1 || true"));
        appendLog(sb.toString());
        logCard.setVisibility(View.VISIBLE);
    }

    // ==================== 状态（进 App 自动检测，不弹授权框） ====================
    /** 三件套形态："ready"=都是系统应用且启用、"disabled"=已挂载但被禁用（启动器看不到 Play 商店）、"user"=装成了普通应用、""=未安装。只查 PackageManager。 */
    private String gmsState() {
        int sys = 0, user = 0, disabled = 0;
        for (String p : new String[]{"com.google.android.gsf", "com.google.android.gms", "com.android.vending"}) {
            try {
                android.content.pm.ApplicationInfo ai = getPackageManager().getApplicationInfo(p, 0);
                if ((ai.flags & android.content.pm.ApplicationInfo.FLAG_SYSTEM) != 0) sys++; else user++;
                if (!ai.enabled) disabled++;
            } catch (Exception ignored) {}
        }
        if (sys == 3) return disabled > 0 ? "disabled" : "ready";
        return user > 0 ? "user" : "";
    }
    /** KernelSU LKM 已加载（/proc/modules 里有 kernelsu）——不需要 su 就能判断"本次开机已点火"。 */
    private static boolean ksuLoaded() {
        try (BufferedReader r = new BufferedReader(new FileReader("/proc/modules"))) {
            String s; while ((s = r.readLine()) != null) if (s.contains("kernelsu")) return true;
        } catch (Exception ignored) {}
        return false;
    }

    private boolean kitLogShown = false;
    private void refresh() {
        new Thread(() -> {
            if (!kitLogShown) {
                kitLogShown = true;
                String kitLog = Loopback.checkKitRunLog(this);
                if (kitLog != null) {
                    String tail = kitLog.length() > 1500 ? "…" + kitLog.substring(kitLog.length() - 1500) : kitLog;
                    appendLog("\n== 本次开机的 GMS 流程输出（kit-run.log 尾部）==\n" + tail + (kitLog.endsWith("\n") ? "" : "\n"));
                }
            }
            // root：① App 自己的 su（SukiSU Nova 里授权过）② 内核里已加载 KernelSU ③ 本进程里已有回环连接 ④ 本次开机流程跑成功过
            String rc = rootCheck();
            boolean appSu = rc.contains("已 root");
            boolean ksu = appSu || ksuLoaded();
            String raw = "";
            if (appSu) raw = capture(suPath, "-c", "sh /data/local/tmp/stepx-kit/kit.sh status");
            else if (Loopback.connected() || (Shizuku.pingBinder() && Shizuku.checkSelfPermission() == PackageManager.PERMISSION_GRANTED)) raw = runShellSync(new String[]{"su", "-c", "sh /data/local/tmp/stepx-kit/kit.sh status"}, 60);
            boolean viaConn = raw != null && raw.contains("uid=0") && raw.contains("kit_dir");
            // GMS 只可能由 root 挂成系统应用，所以"三件套已是系统应用"本身就证明本次开机已点火
            boolean gmsMounted = "ready".equals(gmsState());
            boolean root = appSu || ksu || viaConn || Loopback.bootOk(this) || Loopback.bootRootOk(this) || gmsMounted;
            boolean inferred = !appSu && !ksu && !viaConn && !Loopback.bootOk(this) && !Loopback.bootRootOk(this) && gmsMounted;
            Map<String, String> m = new TreeMap<>();
            if (raw != null) for (String line : raw.split("\n")) { int i = line.indexOf('='); if (i > 0 && !line.startsWith("20") && !line.contains("Shizuku")) m.put(line.substring(0, i), line.substring(i + 1)); }
            // GMS：PackageManager 看三件套是否已是系统应用（挂载后立刻可见）；有 kit status 时再核对 6 个挂载点
            String gs = gmsState();
            String[] mounts = {"mount_product_priv-app", "mount_product_etc_permissions", "mount_product_etc_sysconfig", "mount_product_etc_default-permissions", "mount_system_ext_priv-app", "mount_system_ext_etc_permissions"};
            int yes = 0; for (String k : mounts) if ("yes".equals(m.get(k))) yes++;
            boolean gms = ("ready".equals(gs) || "disabled".equals(gs)) && (yes == 0 || yes == mounts.length);
            final boolean gmsDisabled = "disabled".equals(gs);
            final String s = (root ? "● root  有" + (inferred ? "(由 GMS 已挂载推断)" : "") : "● root  " + (Loopback.bootUnknown(this) ? "?" : "无")) + (ksu && !appSu ? "(KernelSU 已加载)" : "") + "      " + (gmsDisabled ? "● GMS  已挂载但被禁用（按「安装 GMS」修复）" : gms ? "● GMS  已就绪" : "user".equals(gs) ? "● GMS  普通应用形态（异常）" : "● GMS  未就绪") + (m.containsKey("gms_procs") ? "  (" + m.get("gms_procs") + " 进程)" : "");
            setStatus(s);
            statusLine.setTextColor(root && gms && !gmsDisabled ? GREEN : root ? 0xFFF59E0B : RED);
            String hint;
            if (!appInstalled(MGR)) hint = "下一步：按「获取临时 root」安装 SukiSU Nova 管理器并点火。";
            else if (gms && root) hint = "一切就绪 ✅ 每次开机解锁后会自动：本机 adb 回环 → 点火 → GMS（会弹一次「允许 USB 调试？」，点允许即可）。也可手动按右侧「安装 GMS」。" + (appSu ? "" : "　提示：在 SukiSU Nova 里给 StepX Kit 开 su，状态会更准。");
            else if (!root) hint = Loopback.configured() ? "下一步：按「获取临时 root」点火（经本机 adb 回环，会弹一次授权；点火期间不要碰屏幕）。开机后也会自动做。" : Shizuku.pingBinder() ? "下一步：按「获取临时 root」点火（经 Shizuku，不要碰屏幕）。" : "下一步：本机 adb 回环不可用（" + Loopback.lastError + "）；可启动 Shizuku 或用电脑 adb 点火，然后按「获取临时 root」。";
            else if (gmsDisabled) hint = "三件套已被禁用（启动器看不到 Play 商店）：按「安装 GMS」会直接重新启用，不重启界面。";
            else hint = "已有 root：按「安装 GMS」挂载 Google 服务（会弹一次授权；约 1 分钟，手机会重启界面一次）。";
            setHint(hint);
        }).start();
    }
}
