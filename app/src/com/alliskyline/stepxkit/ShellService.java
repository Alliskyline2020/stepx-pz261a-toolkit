package com.alliskyline.stepxkit;

import java.io.ByteArrayOutputStream;
import java.io.BufferedReader;
import java.io.File;
import java.io.InputStreamReader;
import java.util.Arrays;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.TimeUnit;

/**
 * Shizuku UserService：在 Shizuku 进程（uid 2000 / shell 域）内执行命令。
 * 必须有公开无参构造；Shizuku 会用宿主 APK 的 ClassLoader 实例化它。
 */
public class ShellService extends IStepXShell.Stub {
    @Override public String run(String[] cmd, String[] env, String dir, int timeoutSec) {
        try {
            ProcessBuilder pb = new ProcessBuilder(Arrays.asList(cmd));
            pb.redirectErrorStream(true);
            if (dir != null && !dir.isEmpty()) pb.directory(new File(dir));
            if (env != null) {
                Map<String, String> e = new HashMap<>(pb.environment());
                for (int i = 0; i + 1 < env.length; i += 2) e.put(env[i], env[i + 1]);
                pb.environment().clear(); pb.environment().putAll(e);
            }
            Process p = pb.start();
            final ByteArrayOutputStream bo = new ByteArrayOutputStream();
            Thread t = new Thread(() -> {
                try (BufferedReader r = new BufferedReader(new InputStreamReader(p.getInputStream()))) {
                    String s;
                    while ((s = r.readLine()) != null) { synchronized (bo) { bo.write((s + "\n").getBytes("UTF-8")); } }
                } catch (Exception ignored) {}
            });
            t.start();
            if (!p.waitFor(timeoutSec <= 0 ? 300 : timeoutSec, TimeUnit.SECONDS)) { p.destroyForcibly(); return output(bo) + "\n== timeout =="; }
            t.join(3000);
            return output(bo) + "\n== rc=" + p.exitValue() + " ==\n";
        } catch (Exception e) {
            return "shell service error: " + e;
        }
    }
    private static String output(ByteArrayOutputStream bo) { synchronized (bo) { return new String(bo.toByteArray(), java.nio.charset.StandardCharsets.UTF_8); } }
}
