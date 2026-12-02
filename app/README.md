# StepX Kit（APK）

手机端一键：安装 SukiSU Nova → 点火（Shizuku / shell 域）→ 安装套件 → 挂载 GMS。纯 Java、framework-only、无 AndroidX。

## 构建

```bash
# 1) 放二进制（不入库，见根目录 README §7）
#    app/vendor/gms/product/priv-app/{GmsCore/GmsCore.apk,Phonesky/Phonesky.apk}
#    app/vendor/gms/system_ext/priv-app/GoogleServicesFramework/GoogleServicesFramework.apk
#    app/vendor/sukisu-nova.apk
#    app/vendor/oneroot/{exp,one.sh,finish.sh,prepko.sh,fix.sh,ko-syms-*.txt,profile.*.json}
# 2) 构建（需要 JDK 17+ 与 Android SDK build-tools / platforms;android-33）
bash app/build.sh        # → dist/StepXKit.apk（约 300 MB）
adb install -r dist/StepXKit.apk
```
构建时 `build.sh` 会自动下载 Shizuku api/provider（Maven Central）和 R8 8.3.37（Google Maven）；可设 `https_proxy`。SDK 33 自带的 d8 3.3 处理 Shizuku 的 class 会 NPE，所以优先用 `app/vendor/r8/r8.jar`。

## 运行逻辑

| 步骤 | 做法 | 需要 |
| --- | --- | --- |
| ① 释放资源 | 把 assets 里的 kit / gms / oneroot / manager 解到应用私有目录 | — |
| ② 安装 SukiSU Nova | Shizuku 可用 → `pm install -r -g` 静默；否则系统 PackageInstaller（需允许“安装未知应用”） | Shizuku 或用户点一下 |
| ③ 点火 | 把 `exp`（nativeLibraryDir/libstepx_exp.so）和 oneroot 脚本复制到 `/data/local/tmp/oneroot/`，以 **shell 域** 运行 `one.sh`（`MODE=real_cred SPRAY_BACK=uhid`） | shell 域：本机 adb 回环，或 Shizuku（无线调试） |
| ④ 套件 + GMS | `install.sh`（只复制 kit 到 `/data/local/tmp/stepx-kit`）→ `kit.sh gms`（hal-patch + hal-bind + 挂载 + 重启界面 + 相机 warmup + 末尾 `adb-hardening` 收窄 adbd）。HAL 补丁只在这条流程里，「获取临时 root」不碰 | root（App 自身 `su` 需在 SukiSU Nova 授权；否则自动经 shell → su） |

- App 自身域（`untrusted_app`）**打不开 `/dev/uhid`**（已实测 FileNotFoundException），所以 ③ 必须拿到 shell 域。
- **本机 adb 回环（v1.2）**：`AdbClient.java` 是纯 Java 的最小 adb 客户端（CNXN/AUTH/OPEN/WRTE/CLSE，RSA-2048 自管理，公钥为 mincrypt 524 字节格式），连 `::1`/`127.0.0.1`:5555。前提是 adbd 监听 TCP：`setprop persist.adb.tcp.port 5555`（一次性，root；脚本 `scripts/device/adb-tcp-enable.sh`）。首次连接本机会弹「允许 USB 调试？」——本机实测**自动接受**，所以 `kit.sh adb-hardening` 会在拿到 root 后把监听收窄到 `[::1]:5555`（非 persist 属性，每次开机自动重设）。
- KernelSU 不弹 root 请求框，App 自己的 `su` 要在 SukiSU Nova 里手动允许；走 shell→su 则不需要。
- **开机自启**：`BootReceiver`（BOOT_COMPLETED 后）启动前台服务 `AutoService`，等 45s：有 root → `kit.sh all`；无 root → 本机 adb 回环拿 shell → 点火 → shell→su `install.sh`（首次）+ `kit.sh all`。全部在解锁后约 1 分钟内完成，软重启发生在开相机/播视频之前。日志 `/sdcard/Android/data/com.alliskyline.stepxkit/files/auto.log`。
- **两个独立入口**（v1.3）：「🔑 获取临时 root」（释放资源 → 装管理器 → 已有 root 则跳过，否则点火）和「📦 安装 GMS」（需要 root → install.sh → kit.sh gms）。只要 root 不要 Google 的人按左边就够。
- **kit.sh 必须脱离 App 进程跑**：`kit.sh gms/all` 会 `kill system_server`，zygote 重启时 App 进程一起被杀 → 回环连接断 → adbd 掐掉正在跑的 shell 子进程，脚本在 kill 之后就没了（`pm enable`、相机预热、adb-hardening 全不执行）。所以 App 用 `setsid nohup` 把它放到后台，输出写 `/data/local/tmp/stepx-kit/run.log`，结束后拷到 `getExternalFilesDir()/kit-run.log`，下次打开 App 读取并显示尾部。
- **Play 商店图标不出现**：三件套可能被置为 disabled（`dumpsys package` 里 `enabled=2`），PMS 重扫后沿用该状态。kit.sh 在 `gms_mount` 末尾和 `restart_framework` 的 kill **之前**都会 `pm enable` 三件套，脚本即便被掐断状态也已写下去。
- **（旧）「一键完成」顺序**：释放资源 → 管理器 → root（先 App 自己的 su，再 shell→su 查 `id`，都没有才点火；本次开机只能点一次火）→ 若 GMS 已挂载则跳过（不重复软重启）。每步一行、状态原地更新；整条流程只弹一次授权。
- **授权弹窗是"每条连接一次"**（实测，StepOS Android 16）：adbd 对每一条新的 TCP 连接都弹「允许 USB 调试？」，连 `adb_keys` 里已授权的密钥、真正的 adb 客户端也不例外（USB 不弹）。所以 App **整个进程只建一条连接并复用**（`Loopback` 缓存），每次开机自启 / 每次「一键完成」各只弹一次；状态刷新只探测端口、不建连接。
- **开机自启**：`BootReceiver`（BOOT_COMPLETED 后）启动前台服务 `AutoService`，等 45s：有 root → `kit.sh all`；无 root → 本机 adb 回环拿 shell → 点火 → shell→su `install.sh`（首次）+ `kit.sh all`。全部在解锁后约 1 分钟内完成，软重启发生在开相机/播视频之前。日志 `/sdcard/Android/data/com.alliskyline.stepxkit/files/auto.log`。同一次开机只跑一次（boot_id 守卫；GMS 已挂载也跳过）。
- **StepOS 会拦第三方应用的 BOOT_COMPLETED 和 JobScheduler**（`StepOSAppMonitor: COLD_START allowed=false` / `Job or sync is forbidden`），必须在「手机管家/安全（com.stepos.safe）→ 自启动管理」里给 StepX Kit 开自启动，否则开机自启不会触发（兜底的 `AutoJob` 持久化 job 同样被拦）。没加白时手动打开 App 点「一键完成」即可。
- 调试：`adb shell am broadcast -a com.alliskyline.stepxkit.AUTO_RUN -n com.alliskyline.stepxkit/.BootReceiver --ez dry_run true`（只探测链路；后台广播不允许起前台服务，会退化为广播内执行，dry-run 几秒即完）。真实的完整流程请走 BOOT_COMPLETED 或界面「一键完成」。
- 签名密钥 `app/keystore/stepxkit.jks`（已入库，便于覆盖安装；密码 `stepxkit2026`，可自行替换）。

## 排错

- 状态栏 `GmsCore 域名解析: FAIL` → 代理 DNS 问题，见根目录 README §4.2。
- 「一键完成」停在 ③ 且提示 NEED_REBOOT → 本次开机已点火过一次，重启再按。
- 停在 ② → 没允许“安装未知应用”，系统会自动打开设置页；或直接用 Shizuku。

- **（12-03）方案 B 下 APK 为可选**：推荐 Termux 自启（根目录 README §5），不需要本 APK。装了 APK 也**不要**在 StepOS 里给它开自启动，和 Termux 自启撞车会触发 Rescue Party。APK 仍可用于释放资源 / 装管理器 / 手动按钮带实时进度。

