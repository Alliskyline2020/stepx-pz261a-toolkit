package com.alliskyline.stepxkit;

/** 由 Shizuku UserService 加载，运行在 Shizuku 进程（shell 域，uid 2000）。 */
interface IStepXShell {
    /** 同步执行命令，返回合并后的 stdout+stderr；timeoutSec 超时后销毁进程。 */
    String run(in String[] cmd, in String[] env, String dir, int timeoutSec);
}
