package com.alliskyline.stepxkit;

import android.content.Context;

import java.io.BufferedReader;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStreamReader;
import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Date;
import java.util.List;
import java.util.Locale;

/**
 * 流程状态（手动「获取临时 root」「安装 GMS」和开机自启共用），界面实时显示。
 * - 进程内单例 + 监听器：Activity 在前台时逐行刷新（步骤 ⏳→✅、提示、日志）
 * - 持久化到 getExternalFilesDir()/flow-state.txt：挂载 GMS 会软重启、App 进程被杀，重开后要能看到"本次开机自启做到哪了"
 * - 开机自启时 App 不在前台：AutoService 会尝试把 Activity 拉到前台（需系统允许后台弹出界面），同时用通知栏显示当前步骤
 */
final class FlowState {
    interface Listener { void onChanged(); }
    private static final List<Listener> listeners = new ArrayList<>();
    static String title = "", bootId = "", hint = "";
    static boolean running = false;
    static final List<String> names = new ArrayList<>();
    static final List<String> marks = new ArrayList<>();
    static final StringBuilder log = new StringBuilder();
    private static String lastLogRendered = "";

    private FlowState() {}

    static File file(Context ctx) {
        File ext = ctx.getExternalFilesDir(null);
        return ext == null ? new File(ctx.getFilesDir(), "flow-state.txt") : new File(ext, "flow-state.txt");
    }
    static String currentBootId() { String s = readFile("/proc/sys/kernel/random/boot_id"); return s == null ? "?" : s.trim(); }
    static boolean isThisBoot() { return !bootId.isEmpty() && bootId.equals(currentBootId()); }

    static synchronized void begin(Context ctx, String t, String[] stepNames) {
        title = t; bootId = currentBootId(); names.clear(); marks.clear();
        for (String n : stepNames) { names.add(n); marks.add(null); }
        log.setLength(0); hint = ""; running = true;
        persist(ctx); fire();
    }
    static synchronized void step(Context ctx, int n, String mark) {
        if (n - 1 >= 0 && n - 1 < marks.size()) marks.set(n - 1, mark);
        persist(ctx); fire();
    }
    static synchronized void hint(Context ctx, String h) { hint = h == null ? "" : h; persist(ctx); fire(); }
    static synchronized void logLine(Context ctx, String s) {
        String line = new SimpleDateFormat("MM-dd HH:mm:ss ", Locale.US).format(new Date()) + s;
        if (!line.endsWith("\n")) line += "\n";
        log.append(line);
        if (log.length() > 60000) log.delete(0, log.length() - 40000);   // 粗略限长
        Loopback.fileLog(ctx, line);
        persist(ctx); fire();
    }
    static synchronized void finish(Context ctx) { running = false; persist(ctx); fire(); }

    static synchronized String renderSteps() {
        StringBuilder sb = new StringBuilder();
        if (title.isEmpty()) return "";
        sb.append("【").append(title).append(isThisBoot() ? "·本次开机" : "·上次开机").append(running ? "·进行中" : "").append("】\n");
        for (int i = 0; i < names.size(); i++) if (marks.get(i) != null) sb.append(names.get(i)).append("  ").append(marks.get(i)).append('\n');
        return sb.toString();
    }
    static synchronized String renderLog() { lastLogRendered = log.toString(); return lastLogRendered; }

    static void addListener(Listener l) { synchronized (listeners) { listeners.add(l); } }
    static void removeListener(Listener l) { synchronized (listeners) { listeners.remove(l); } }
    private static void fire() {
        List<Listener> copy;
        synchronized (listeners) { copy = new ArrayList<>(listeners); }
        for (Listener l : copy) l.onChanged();
    }

    private static void persist(Context ctx) {
        try (FileOutputStream fo = new FileOutputStream(file(ctx))) {
            String s = title + "\n" + bootId + "\n" + (running ? "1" : "0") + "\n" + hint + "\n"
                    + String.join("\u0001", names) + "\n" + String.join("\u0001", marks) + "\n<<<log>>>\n" + log;
            fo.write(s.getBytes("UTF-8"));
        } catch (IOException ignored) {}
    }
    static synchronized void load(Context ctx) {
        File f = file(ctx);
        if (!f.isFile()) return;
        try (BufferedReader r = new BufferedReader(new InputStreamReader(new FileInputStream(f), "UTF-8"))) {
            title = nz(r.readLine()); bootId = nz(r.readLine()); running = "1".equals(nz(r.readLine())); hint = nz(r.readLine());
            String n = r.readLine(), m = r.readLine();
            names.clear(); marks.clear();
            if (n != null && !n.isEmpty()) for (String x : n.split("\u0001")) names.add(x);
            if (m != null && !m.isEmpty()) for (String x : m.split("\u0001", -1)) marks.add(x.isEmpty() ? null : x);
            while (marks.size() < names.size()) marks.add(null);
            String line; StringBuilder sb = new StringBuilder();
            while ((line = r.readLine()) != null) if ("<<<log>>>".equals(line)) break;
            while ((line = r.readLine()) != null) sb.append(line).append('\n');
            log.setLength(0); log.append(sb);
            // 进程重启过（软重启）却还标着"进行中"：说明流程被打断，按结束处理
            if (running) running = Loopback.flowBusy();
        } catch (IOException ignored) {}
    }
    private static String nz(String s) { return s == null ? "" : s; }
    static String readFile(String path) {
        try (BufferedReader r = new BufferedReader(new InputStreamReader(new FileInputStream(path), "UTF-8"))) { return r.readLine(); }
        catch (Exception e) { return null; }
    }
}
