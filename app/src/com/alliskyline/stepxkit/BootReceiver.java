package com.alliskyline.stepxkit;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;

import java.io.BufferedReader;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStreamReader;
import java.text.SimpleDateFormat;
import java.util.Date;
import java.util.Locale;

/**
 * 开机后自动完成「点火 → 套件 → GMS」，不需要电脑（也不需要 Shizuku）。
 *
 *  1) BOOT_COMPLETED（或任何 App 发 AUTO_RUN，可配合自动化）→ 启动前台服务 AutoService（流程太长，不能在广播里硬扛）
 *  2) 等 45s（点火在开机 1 分钟左右成功率最高）
 *  3) App 自身 su 可用 → 直接 install.sh（首次）+ kit.sh all
 *  4) 否则走本机 adb 回环（127.0.0.1 / ::1 :5555，由 persist.adb.tcp.port 开出）拿 shell → fire.sh 点火
 *     → 再经 shell→su 执行 install.sh + kit.sh all（末尾 adb-hardening 把 adbd 收窄回 [::1]）
 *  extra dry_run=true：只探测链路（本机 adb 是否可用、是否已有 root），不点火、不软重启。
 *  日志：getExternalFilesDir()/auto.log（adb shell cat /sdcard/Android/data/com.alliskyline.stepxkit/files/auto.log）
 *
 * 整个流程在解锁后 1 分钟内完成，软重启发生在开相机/播视频之前，所以 HAL 连锁反应基本无感
 * （10 月 Termux:Boot + DFRoot 自启就是同样的时机）。
 */
public class BootReceiver extends BroadcastReceiver {
    static final String ACTION_AUTO_RUN = "com.alliskyline.stepxkit.AUTO_RUN";

    @Override public void onReceive(Context ctx, Intent intent) {
        boolean boot = Intent.ACTION_BOOT_COMPLETED.equals(intent.getAction());
        if (!boot && !ACTION_AUTO_RUN.equals(intent.getAction())) return;
        SharedPreferences p = ctx.getSharedPreferences("kit", Context.MODE_PRIVATE);
        if (boot && !p.getBoolean("auto_boot", true)) return;
        if (boot) AutoJob.schedule(ctx);   // 兜底：万一这次广播到了、下次被拦
        if (startAuto(ctx, intent.getBooleanExtra("dry_run", false), boot ? 45000L : 0L)) return;
        // 后台（非 BOOT_COMPLETED 豁免）不允许起前台服务：退化为在广播里 goAsync 硬扛。
        // dry-run 几秒就完；真实流程请在 App 界面点「一键完成」，或 adb shell am start-foreground-service 调起。
        final long delay = boot ? 45000L : 0L;
        final boolean dry = intent.getBooleanExtra("dry_run", false);
        final PendingResult pr = goAsync();
        new Thread(() -> {
            File log = logFile(ctx);
            boolean locked = dry || Loopback.flowTryStart("开机自启");
            if (!locked) log(log, "「" + Loopback.flowOwner() + "」正在运行，跳过");
            try { if (locked) { Thread.sleep(delay); auto(ctx, log, dry); } } catch (Exception e) { log(log, "error: " + e); } finally { if (!dry) Loopback.flowDone(); pr.finish(); }
        }, "stepx-auto-fallback").start();
    }

    /** 启动前台服务承载自启流程；起得来返回 true，否则（后台限制）返回 false 由调用方自行兜底。 */
    static boolean startAuto(Context ctx, boolean dry, long delayMs) {
        // 本次开机已经跑过/已完成就不必再拉服务（省得为了一个"跳过"去起前台服务）
        if (!dry && (Loopback.bootOk(ctx) || Loopback.flowBusy())) {
            log(logFile(ctx), "startAuto: 本次开机已完成或有流程在跑（" + Loopback.flowOwner() + "），不启动");
            return true;
        }
        Intent svc = new Intent(ctx, AutoService.class)
                .putExtra(AutoService.EXTRA_DRY_RUN, dry)
                .putExtra(AutoService.EXTRA_DELAY_MS, delayMs);
        try { ctx.startForegroundService(svc); return true; }
        catch (IllegalStateException e) {
            log(logFile(ctx), "startForegroundService 不允许（" + e.getClass().getSimpleName() + "）");
            return false;
        }
    }

    static void auto(Context ctx, File log, boolean dry) throws IOException {
        if (!Loopback.extractAssets(ctx, s -> log(log, s))) { log(log, "资源释放失败"); return; }
        String kit = Loopback.KIT_DIR + "/kit.sh";
        String install = "if [ ! -f " + kit + " ]; then sh " + ctx.getFilesDir() + "/kit/install.sh " + ctx.getFilesDir() + "/kit; fi";

        // 1) App 自身 su（SukiSU Nova 里给 StepX Kit 授权过）
        if (runSu(ctx, "id", 10).contains("uid=0")) {
            log(log, "app su: 已有 root ✅");
            if (dry) { log(log, "dry-run: 跳过 GMS"); return; }
            if (runSu(ctx, "mountpoint -q /product/priv-app && echo MOUNTED", 10).contains("MOUNTED")) { log(log, "GMS 本次开机已挂载，跳过"); return; }
            log(log, "回环端口: " + runSu(ctx, Loopback.ENSURE_PORT_CMD, 15).trim());
            log(log, "套件: " + runSu(ctx, install, 300));
            // kit.sh all 会重启界面 → App 进程会被杀 → 必须脱离本进程后台跑；结果看 kit-run.log
            String cmd = Loopback.kitDetachedCmd(ctx, "all");
            String g = cmd == null ? "no ext dir" : runSu(ctx, cmd, 30);
            log(log, "GMS 流程已后台启动（" + g + "）；界面即将重启，结果见 kit-run.log");
            return;
        }
        // 2) 本机 adb 回环 → shell（首次连接会弹一次「允许 USB 调试？」，用户没看到就多等几轮）
        String probe = null;
        for (int i = 1; i <= 3; i++) {
            probe = Loopback.run(ctx, new String[]{"id"}, 5);
            if (probe != null && probe.contains("uid=2000")) break;
            log(log, "本机 adb 回环第 " + i + " 次未连上: " + Loopback.lastError + (i < 3 ? "，10s 后重试" : ""));
            if (i < 3) try { Thread.sleep(10000); } catch (InterruptedException ignored) { return; }
        }
        if (probe == null || !probe.contains("uid=2000")) return;
        log(log, "本机 adb 回环: shell ✅");
        String suViaShell = Loopback.run(ctx, new String[]{"su", "-c", "id"}, 5);
        if (suViaShell != null && suViaShell.contains("uid=0")) {
            log(log, "shell→su: 已有 root ✅");
        } else {
            log(log, "shell→su: 无 root，准备点火（不要碰屏幕）");
            if (dry) { log(log, "dry-run: 跳过点火"); return; }
            File fire;
            try { fire = Loopback.prepareFireScript(ctx); } catch (IOException e) { log(log, "fire.sh 生成失败: " + e); return; }
            String out = Loopback.run(ctx, new String[]{"/system/bin/sh", fire.getAbsolutePath()}, 300);
            log(log, "点火: " + (out == null ? "失败 — " + Loopback.lastError : out));
            if (out == null || !out.contains("RESULT=OK")) {
                log(log, "点火未成功" + (out != null && out.contains("NEED_REBOOT") ? "（本次开机已点过一次，需重启手机）" : "（成功率不是 100%，重启后再试）"));
                return;
            }
            Loopback.markRootOk(ctx);
        }
        // 新机器：第一次有 root 就把本机 adb 回环打开
        String port = Loopback.run(ctx, new String[]{"su", "-c", Loopback.ENSURE_PORT_CMD}, 15);
        if (port != null && port.contains("5555")) log(log, "本机 adb 回环端口已就绪 (5555)");
        if (dry) { log(log, "dry-run: 跳过 GMS"); return; }
        // 3) 套件（首次）+ GMS，经 shell → su（已挂载则跳过，避免重复软重启）
        String mounted = Loopback.run(ctx, new String[]{"su", "-c", "mountpoint -q /product/priv-app && echo MOUNTED"}, 10);
        if (mounted != null && mounted.contains("MOUNTED")) { log(log, "GMS 本次开机已挂载，跳过"); return; }
        log(log, "套件: " + Loopback.run(ctx, new String[]{"su", "-c", install}, 300));
        String cmd = Loopback.kitDetachedCmd(ctx, "all");
        String g = cmd == null ? null : Loopback.run(ctx, new String[]{"su", "-c", cmd}, 30);
        log(log, "GMS 流程已后台启动（" + g + "）；界面即将重启，结果见 kit-run.log");
    }

    // ---------- helpers ----------
    static File logFile(Context ctx) {
        File ext = ctx.getExternalFilesDir(null);
        return ext == null ? new File(ctx.getFilesDir(), "auto.log") : new File(ext, "auto.log");
    }
    static void log(File f, String s) {
        String line = new SimpleDateFormat("MM-dd HH:mm:ss", Locale.US).format(new Date()) + " " + s;
        try (FileOutputStream fo = new FileOutputStream(f, true)) { fo.write((line.endsWith("\n") ? line : line + "\n").getBytes("UTF-8")); } catch (IOException ignored) {}
    }
    /** App 自身域执行 su -c cmd。 */
    private static String runSu(Context ctx, String cmd, int timeoutSec) { return run(new String[]{"su", "-c", cmd}, timeoutSec); }
    static String run(String[] argv, int timeoutSec) {
        try {
            Process p = new ProcessBuilder(argv).redirectErrorStream(true).start();
            StringBuilder sb = new StringBuilder();
            Thread t = new Thread(() -> { try (BufferedReader r = new BufferedReader(new InputStreamReader(p.getInputStream()))) { String s; while ((s = r.readLine()) != null) synchronized (sb) { sb.append(s).append('\n'); } } catch (IOException ignored) {} });
            t.start();
            if (!p.waitFor(timeoutSec, java.util.concurrent.TimeUnit.SECONDS)) { p.destroyForcibly(); synchronized (sb) { sb.append("== timeout ==\n"); } }
            t.join(2000);
            synchronized (sb) { return sb.toString(); }
        } catch (Exception e) { return ""; }
    }
}
