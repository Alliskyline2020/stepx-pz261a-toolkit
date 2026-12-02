package com.alliskyline.stepxkit;

import android.app.job.JobInfo;
import android.app.job.JobParameters;
import android.app.job.JobScheduler;
import android.app.job.JobService;
import android.content.ComponentName;
import android.content.Context;

/**
 * 冷启动兜底：StepOS 的「自启动管理」会拦截第三方应用的 BOOT_COMPLETED（StepOSAppMonitor: COLD_START allowed=false），
 * 10 月 DFRoot 就是这样被拦的。JobScheduler 的持久化 job 不走广播，重启后由系统直接把进程拉起来——
 * 这里在开机约 1 分钟后触发同样的自启流程（BootReceiver.startAuto）。
 * 调度：MainActivity.onCreate / BOOT_COMPLETED 时 schedule()；persisted，重启保留（需 RECEIVE_BOOT_COMPLETED）。
 */
public class AutoJob extends JobService {
    static final int JOB_ID = 1001;

    static void schedule(Context ctx) {
        try {
            JobScheduler js = ctx.getSystemService(JobScheduler.class);
            JobInfo ji = new JobInfo.Builder(JOB_ID, new ComponentName(ctx, AutoJob.class))
                    .setMinimumLatency(60_000L)          // 开机后约 1 分钟（elapsedRealtime 从开机算）
                    .setOverrideDeadline(10 * 60_000L)
                    .setPersisted(true)
                    .build();
            js.schedule(ji);
        } catch (Exception ignored) {}
    }

    @Override public boolean onStartJob(JobParameters params) {
        BootReceiver.log(BootReceiver.logFile(this), "job: 触发自启（BOOT_COMPLETED 兜底）");
        if (BootReceiver.startAuto(this, false, 45_000L)) return false;   // 前台服务已接手
        // 起不了前台服务就在 job 线程里跑（job 最长约 10 分钟，流程 3–5 分钟够用）
        final JobParameters p = params;
        if (!Loopback.flowTryStart("开机自启(job)")) { BootReceiver.log(BootReceiver.logFile(this), "job: 「" + Loopback.flowOwner() + "」正在运行，跳过"); return false; }
        new Thread(() -> {
            java.io.File log = BootReceiver.logFile(this);
            try { Thread.sleep(45_000L); BootReceiver.auto(this, log, false); }
            catch (Exception e) { BootReceiver.log(log, "job error: " + e); }
            finally { Loopback.flowDone(); jobFinished(p, false); }
        }, "stepx-auto-job").start();
        return true;
    }

    @Override public boolean onStopJob(JobParameters params) { return false; }
}
