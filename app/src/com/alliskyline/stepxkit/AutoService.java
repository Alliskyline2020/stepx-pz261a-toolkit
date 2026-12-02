package com.alliskyline.stepxkit;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.Service;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.os.IBinder;
import java.io.BufferedReader;
import java.io.FileReader;

import java.io.File;

/**
 * 前台服务：承载开机自启的长流程（等 45s → 本机 adb 回环 → 点火 → install.sh → kit.sh all，最长十几分钟）。
 * delay_ms：BOOT_COMPLETED 传 45000（点火在开机 1 分钟左右成功率最高）；手动 AUTO_RUN 传 0。
 * 不能在 BroadcastReceiver 里 goAsync() 硬扛（广播 ANR 超时远短于此），所以 BootReceiver 只负责启动它。
 */
public class AutoService extends Service {
    static final String EXTRA_DRY_RUN = "dry_run", EXTRA_DELAY_MS = "delay_ms";
    private static final String CHANNEL = "autostart";

    private static String readFile(String path) {
        try (BufferedReader r = new BufferedReader(new FileReader(path))) { return r.readLine(); } catch (Exception e) { return null; }
    }

    @Override public int onStartCommand(Intent intent, int flags, int startId) {
        final boolean dry = intent != null && intent.getBooleanExtra(EXTRA_DRY_RUN, false);
        final long delay = intent == null ? 0 : intent.getLongExtra(EXTRA_DELAY_MS, 0);
        // 用 startForegroundService() 拉起的服务必须先 startForeground()，否则 ~10s 后系统会以
        // "did not then call Service.startForeground()" 强杀进程（StepOS 再提示"因自身权限闪退"）——所以放在最前面
        startForeground();
        // BOOT_COMPLETED 与 JobScheduler 兜底可能都触发：同一次开机只跑一次（dry-run 不受限）
        String bootId = readFile("/proc/sys/kernel/random/boot_id");
        SharedPreferences p = getSharedPreferences("kit", MODE_PRIVATE);
        if (!dry && bootId != null && bootId.equals(p.getString("last_auto_boot_id", null))) {
            BootReceiver.log(BootReceiver.logFile(this), "auto service: 本次开机已跑过，跳过");
            stopForeground(true); stopSelf();
            return START_NOT_STICKY;
        }
        if (!dry && bootId != null) p.edit().putString("last_auto_boot_id", bootId).apply();
        if (!dry && !Loopback.flowTryStart("开机自启")) {
            BootReceiver.log(BootReceiver.logFile(this), "auto service: 「" + Loopback.flowOwner() + "」正在运行（用户已手动开始），跳过");
            stopForeground(true); stopSelf();
            return START_NOT_STICKY;
        }
        if (!dry && Loopback.bootOk(this)) {
            BootReceiver.log(BootReceiver.logFile(this), "auto service: 本次开机已由手动流程完成，跳过");
            Loopback.flowDone();
            stopForeground(true); stopSelf();
            return START_NOT_STICKY;
        }
        new Thread(() -> {
            File log = BootReceiver.logFile(this);
            try {
                BootReceiver.log(log, "=== auto service (" + (dry ? "dry-run" : "real") + (delay > 0 ? ", wait " + delay / 1000 + "s" : "") + ") ===");
                if (delay > 0) Thread.sleep(delay); // 开机后 1 分钟左右点火成功率最高
                BootReceiver.auto(this, log, dry);
            } catch (Exception e) {
                BootReceiver.log(log, "error: " + e);
            } finally {
                if (!dry) Loopback.flowDone();
                stopForeground(true);
                stopSelf();
            }
        }, "stepx-auto").start();
        return START_NOT_STICKY;
    }

    private void startForeground() {
        NotificationManager nm = (NotificationManager) getSystemService(NOTIFICATION_SERVICE);
        nm.createNotificationChannel(new NotificationChannel(CHANNEL, "StepX Kit 自启", NotificationManager.IMPORTANCE_LOW));
        PendingIntent pi = PendingIntent.getActivity(this, 0, new Intent(this, MainActivity.class), PendingIntent.FLAG_IMMUTABLE);
        Notification n = new Notification.Builder(this, CHANNEL)
                .setSmallIcon(android.R.drawable.ic_menu_manage)
                .setContentTitle("StepX Kit")
                .setContentText("开机自启：本机 adb → 点火 → GMS（约 1 分钟，期间不要碰屏幕）")
                .setContentIntent(pi)
                .setOngoing(true)
                .build();
        // targetSdk 33：Android 14+ 不要求声明类型；传类型反而要求 manifest 声明（specialUse 需 platform 34 编译）
        startForeground(1, n);
    }

    @Override public IBinder onBind(Intent intent) { return null; }
}
