package com.alliskyline.stepxkit;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import java.io.BufferedReader;
import java.io.InputStreamReader;

/** 开机后若已（被电脑 adb）点火，则自动应用 GMS。未 root 时什么都不做。 */
public class BootReceiver extends BroadcastReceiver {
    @Override public void onReceive(Context ctx, Intent intent) {
        if (!Intent.ACTION_BOOT_COMPLETED.equals(intent.getAction())) return;
        SharedPreferences p = ctx.getSharedPreferences("kit", Context.MODE_PRIVATE);
        if (!p.getBoolean("auto_boot", true)) return;
        final PendingResult pr = goAsync();
        new Thread(() -> {
            try {
                Thread.sleep(20000); // 等系统稳定
                if (!rooted()) return;
                run("su", "-c", "sh /data/local/tmp/stepx-kit/kit.sh gms");
            } catch (Exception ignored) {
            } finally { pr.finish(); }
        }).start();
    }
    private static boolean rooted() { return run("su", "-c", "id").contains("uid=0"); }
    private static String run(String... argv) {
        try {
            Process p = new ProcessBuilder(argv).redirectErrorStream(true).start();
            StringBuilder sb = new StringBuilder();
            try (BufferedReader r = new BufferedReader(new InputStreamReader(p.getInputStream()))) {
                String s; while ((s = r.readLine()) != null) sb.append(s).append('\n');
            }
            p.waitFor(); return sb.toString();
        } catch (Exception e) { return ""; }
    }
}
