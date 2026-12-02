# stepx-pz261a-toolkit

StepX PZ261A（STEPX Neo，代号 `pandora`，平台 `canoe`，SoC SM8845 / Snapdragon 8 Gen 5，Android 16）的**临时 root + 原生 GMS** 一体化方案与设备研究脚本。

本仓库包含脚本、源码、文档，以及方案所需的安装包与套件（`packages/`）；**不包含**内核模块、boot 镜像或 kallsyms。

> 用途：在**自己拥有**的设备上做安全研究、设备维护与取证导出。请勿用于未授权设备。

---

## 1. 设备与前提

| 项目 | 值 |
| --- | --- |
| 型号 / 代号 | PZ261A / pandora |
| 平台 / SoC | canoe / SM8845（Snapdragon 8 Gen 5），Adreno 829 |
| 系统 | Android 16（SDK 36），StepOS |
| 构建 | `BQ2A.260122.002-BP2A.250705.008`（`/26`、`/29` 等 OTA 版本） |
| 内核 | `6.12.58-android16-6-g6eb1fd3c6de8-ab21/ab26/ab29-4k`（GKI android16-6.12，4K 页） |
| Bootloader | 已锁（`ro.boot.flash.locked=1`，verifiedbootstate=green，AVB 强制）。ABL **没有** `oem unlock` 命令，OEM 解锁开关是摆设 |
| adb 序列号 | `ZYPZ261A01M68R0002G`（脚本内可改） |

**关键约束**

- 分区受 AVB/dm-verity 保护，改 `/system`、`/product`、`boot` 等会变砖，不要尝试。本方案**只做 bind mount（内存）**，不写任何分区，重启后全部还原。
- 临时 root **每次开机都要重新取得**（成功率不是 100%，失败需重启再试）。
- 只有 **Port 8** 这个 USB 口能枚举 ABL fastboot（`18D1:D00D`）；官方 fastboot 只能连 fastbootd。ABL 与 fastbootd 都不支持 `fetch`。

---

## 2. 方案总览

```
┌──────────────┐    ┌────────────────────────┐    ┌─────────────────────────────────────┐
│ 临时 root     │ →  │ HAL 补丁（bind）        │ →  │ GMS 三件套 + sysconfig（整目录 bind） │ → 重启 framework → Play 商店
│ CVE-2026-99491│    │ libar-gsl.so 3 条指令   │    │ MindTheGapps 16.0.0 (GmsCore/GSF/     │
│ KernelSU LKM │    │ 让 audio HAL 能运行时重启 │    │ Phonesky) + privapp 白名单 + 豁免     │
└──────────────┘    └────────────────────────┘    └─────────────────────────────────────┘
```

root 来路（点火必须以 shell 域运行，因为 `/dev/uhid` 只对 shell/root 开放）：

| 方式 | 适用 | 自动化 |
| --- | --- | --- |
| **方案 B：Termux 自启**（推荐） | 无电脑、无 StepX Kit APK。Termux:Boot 在 BOOT_COMPLETED 跑 `selfroot.sh`：本机 adb 回环拿 shell → 点火 → `kit.sh gms`（需配置 `hips_service` IFW 白名单） | **全自动**（首次部署跑一次 `scripts/mac/termux-install.sh`） |
| **StepX Kit APK → 两个按钮** | 手动：释放资源 → 装 SukiSU Nova → 点火；安装 GMS（带实时进度） | 半自动 |
| **Mac 插 USB** | `scripts/mac/push-kit.sh` + `adb shell su -c 'sh kit.sh all'` | 手动 |

> **APK 的自启组件已在 v1.3.1 删除**（此前方案 A 和方案 B 都会在 BOOT_COMPLETED 后 `kill system_server`，两套同开撞过 Rescue Party）。framework 重启会让 Termux/StepX Kit 被杀、BOOT_COMPLETED 重播，**任何一方第二次触发都不得再次重启**——否则 5 分钟内累计多次就会触发 Rescue Party（弹"恢复出厂 / 再试一次"，实测 12-02 发生过）。`kit.sh restart_framework` 仍保留两道闸：按 boot_id 的锁文件 + "GMS 已挂载则跳过"，所以 `kit.sh gms` 在同一次开机重复调用是安全的 no-op。

> 软重启（`kill system_server`）的副作用（audioserver/cameraserver/media/netd/wificond 连带重启）在**开机后立刻、还没人用相机/播视频时**做基本无感；10 月"Termux:Boot + DFRoot 自启"就是这样。手机自启方案把它放回这个时机。

HAL 补丁**只属于 GMS 流程**（`kit.sh gms/all`），和"只获取临时 root"无关：它存在的唯一原因是软重启。相机没有二进制补丁，只有 `warmup_camera`（重启后开一次相机再返回，消耗 CamX 第一次 teardown 的 abort）。

为什么需要 HAL 补丁：`kill system_server` 让 PMS 重扫 GMS 时，zygote/audioserver 的 onrestart 链会重启 `vendor.audio-hal-aidl`，而该 HAL 在运行时重启必失败（`gsl_init -131`）→ Watchdog 死循环。补丁让 HAL 在 DSP 已就绪时不再放弃（详见 `docs/GMS-SOLUTION.md`）。

---

## 3. 临时 root（CVE-2026-99491）

利用 **CVE-2026-99491**（HID wacom 驱动 `wacom_intuos_pad` 的 UAF，`CONFIG_HID_WACOM=y` 内建），通过 `/dev/uhid` 虚拟 Wacom 设备触发，取得内核读写后用 forged cred + permissive 窗口加载 **KernelSU LKM**（SukiSU Nova v3.0.0 管理器自带 `android16-6.12_kernelsu.ko`，653,664 B，与 `ko-syms-nova.txt` 的 260 个符号精确对齐）。

一次成功后的状态：`su` 可用（`uid=0 context=u:r:ksu:s0`），内核模块 `kernelsu` live，SELinux 收尾后恢复 **Enforcing**，不写任何分区。

**点火要点（实测）**：spray 后端必须 `uhid`、模式 `real_cred`（`one.sh` 默认值已改）；**xattr / tracefs 在本机无效**。开机 1 分钟后、不碰屏幕时首火成功率最高。每次失败 exp 会 PARKED，**必须重启再试**。

```powershell
# Windows
& .\scripts\oneroot-run.ps1 -Mode real_cred -Back uhid -Cpu 7
```
```bash
# Mac：一条命令（点火 + GMS 全做）
bash scripts/mac/gms-up.sh --once
# 或安装为 LaunchAgent 常驻（插线自动）
bash scripts/mac/install-launch-agent.sh
```

前置条件：设备上需安装 **SukiSU Nova**（`com.sukisu.nova`，提供 ksud 与内嵌 LKM），oneroot 套件（`exp`、`profile.json`、`ko-syms-*.txt`、`one.sh`、`prepko.sh`、`finish.sh`、`fix.sh`）解包到 `/data/local/tmp/oneroot/`。**StepX Kit APK 会自动装管理器并释放套件**；套件二进制本身不在本仓库。

---

## 4. 原生 GMS（锁 BL 下成为 /system/priv-app）

> 2026-12-01 更新：此前 README 写的"锁 BL 下无法成为 priv-app / overlay 会崩"**已被推翻**，原因与修法见 `docs/GMS-SOLUTION.md`。

### 4.1 设备端 `scripts/device/stepx-kit/kit.sh`（核心，root 运行）

```sh
sh /data/local/tmp/stepx-kit/kit.sh status     # root / HAL 补丁 / 挂载 / 包 / 进程 / DNS（KEY=VALUE，APK 解析用）
sh /data/local/tmp/stepx-kit/kit.sh hal-patch  # 用本机 /vendor/lib64/libar-gsl.so 现场生成补丁库：校验原始字节 → dd → 校验 md5
sh /data/local/tmp/stepx-kit/kit.sh gms         # hal-bind + gms-mount + restart-framework + 启用三件套（幂等）
sh /data/local/tmp/stepx-kit/kit.sh all         # hal-patch + gms
sh /data/local/tmp/stepx-kit/kit.sh gms-umount | uninstall
```

目录 `$KIT/gms/` 放 MindTheGapps 三件套（`product/priv-app/{GmsCore,Phonesky}`、`system_ext/priv-app/GoogleServicesFramework`）和仓库自带的白名单/sysconfig XML。安装到手机：`bash scripts/mac/push-kit.sh`。

要点：
- **整目录 bind mount**（复制原目录到 /data → 合入 → `chcon system_file` → `mount --bind`），不用 overlayfs + 逐文件 bind（后者 system_server 重启后读到的是 0 字节占位 → 白名单异常 → 启动崩溃 → Rescue Party 强制重启）。
- **必须同时挂 `/product/etc/sysconfig`**：Play 商店的 DownloadService 是 `systemExempted` 前台服务，AOSP 的 `AppRestrictionController.getPotentialSystemExemptionReason` 靠 sysconfig 里 `<allow-in-power-save-except-idle package="com.android.vending"/>` 放行；少了它 Play 商店反复闪退。
- 白名单包名必须是 `com.android.vending`（LiteGapps 写成 `com.google.android.vending` 导致整份白名单失效）。
- HAL 补丁偏移按本机构建校验，OTA 换库会拒绝打补丁（不会变砖，只是 GMS 不可用）。

### 4.2 代理 DNS（Play 提示 Something went wrong 时）

GmsCore/Play 不走 HTTP 代理，只吃系统 DNS。若用 FlClash 等分应用代理：以 GmsCore 的 uid 测 `toybox nc -z -w 8 play.googleapis.com 443`，失败说明 VPN 的 DNS 劫持没生效——在代理 App 里打开「DNS 劫持」、关 IPv6，或把访问控制改为所有应用。APK 的状态栏会直接显示 `GmsCore 域名解析: FAIL`。

### 4.3 Play 商店提示「此设备未获得 Play 保护机制认证」

侧载 GMS 的机器不在 Google 认证库里，Play 会一直弹这条（装 App 一般仍可用，但 Play 保护机制、部分银行/流媒体 App 不可用）。官方出路是**注册 GSF ID**——注意不是 `Settings.Secure.ANDROID_ID`（`settings get secure android_id` 拿到的 SSAID），而是 gservices 库里的 `android_id`：

```bash
adb exec-out "su -c 'cat /data/user/0/com.google.android.gms/databases/gservices.db'" > gservices.db
sqlite3 gservices.db "select value from main where name='android_id';"   # 十进制
python3 -c "print(format(3880794273016162777,'x'))"                      # → 十六进制 35db59d4797fa9d9
```

然后：
1. 浏览器登录**手机上要用的那个 Google 账号**，打开 <https://www.google.com/android/uncertified/> 提交 GSF ID（十六进制/十进制都收）。
2. Play 商店 → 存储 → **清除数据**（只清 Play 商店 `com.android.vending`；**不要清 Google Play 服务/GSF**，否则 GSF ID 重新生成，注册作废）。
3. 重开 Play 商店；生效可能几分钟到 24 小时（实测国产 ROM 常常更久）。查看：Play 商店 → 设置 → 关于 → Play 保护机制认证。

不想等缓存过期，可以强制它重新问：`bash scripts/mac/gms-cert-refresh.sh`（删 gservices 里的 `uncertified_status*` → 重启 GMS → `CHECKIN_NOW` → 读 Google 刚下发的结论，最后一行直接给 ✅/⏳）。注意结论带有效期（可能 75 天），**不删缓存只 `CHECKIN_NOW` 不会重新问**。

本机实测 GSF ID：`35db59d4797fa9d9`（十进制 `3880794273016162777`）。注册与账号绑定；换账号需重新注册，清 GMS 数据后 ID 变化也要重新注册。注册状态跟 GSF ID 走，重启手机、重新挂载 GMS 都不用重注册；但**不要清 Google Play 服务的数据**。

---

## 5. 方案 B：Termux 自启（推荐，不需要 StepX Kit APK）

Termux 是普通 App，打不开 `/dev/uhid`，但它能跑 `adb`：连到本机 adbd（`persist.adb.tcp.port=5555`，Termux 的 adb 密钥在本 ROM 会被自动接受）→ 拿到 shell 域 → 点火 → shell→su 跑 `kit.sh`。

**注意事项**：
- **同源签名**：`com.termux` 与 `com.termux.boot` 共享 `sharedUserId="com.termux"`，必须来自同一签名源（均用 GitHub Releases 版，或均用 F-Droid 版），混用会报错 `INSTALL_FAILED_SHARED_USER_INCOMPATIBLE`（安装器提示「不兼容」）。
- **USB 安装拦截**：StepOS 默认开启 `usb_install_item_switch` 时，`adb install` 会返回 `INSTALL_FAILED_USER_RESTRICTED`，需将 APK 推到 `/sdcard/Download/` 后在手机文件管理器中点击安装。
- **StepOS 后台拦截**：`CommonInterception` 会拦截未加白名单的 `com.termux.boot/.BootJobService`（`Intercept = 15 | Job or sync is forbidden`），`termux-install.sh` 会自动通过 `hips_service` 写入 IFW 放行规则（`/data/system/ifw/ifw.runtime`）及 `deviceidle` 白名单。

### 5.1 首次部署（电脑，一次）

```bash
# 前提：手机已 root（su 可用；首次点火仍需电脑跑一次 oneroot，见 §3）、已同源安装 Termux 并在其内执行 pkg install android-tools
bash scripts/mac/termux-install.sh        # 推 kit + oneroot、装 SukiSU Nova / Termux:Boot、配置 hips_service 白名单、写 boot 脚本、开 adb 回环
```

然后手机上：打开一次 **Termux:Boot** 授权自启动；系统「自启动管理」确认 **Termux** 与 **Termux:Boot** 均在白名单。

### 5.2 之后每次开机（全自动）

BOOT_COMPLETED → Termux:Boot 跑 `~/.termux/boot/stepx-selfroot.sh` → `selfroot.sh`：

1. 按 boot_id `mkdir` 原子锁，同一次开机只跑一次
2. 本机 adb 回环 → `su -c id`：**已有 root 就跳过点火**
3. 没有 root → 跑 `/data/local/tmp/oneroot/one.sh` 点火（成功率不是 100%，失败就重启再试）
4. 等到 uptime ≥ 75 s（PMS 首扫/dexopt 期间动 framework 是 Rescue Party 的主要来源）
5. `setsid nohup sh launch.sh gms` 脱离 adbd 会话跑 `kit.sh gms`（framework 重启会掐断 adbd 并回收子进程组）
6. 轮询 `kit.log` 直到 `RESULT=OK gms`

日志：`adb shell su -c 'cat /data/data/com.termux/files/home/selfroot.log'`；设备侧 `kit.log` 在 `/data/local/tmp/stepx-kit/`。

### 5.3 StepX Kit APK 的角色（可选）

方案 B 下 APK **不再需要**。它仍可用于：首次释放资源（省去电脑推）、装 SukiSU Nova、手动按钮带实时进度。v1.3.1 起 APK 已不含任何自启组件，装了也不会和 Termux 撞车。

## 6. StepX Kit APK（手机端，可选）

`app/`：纯 Java、framework-only、无 AndroidX，`app/build.sh` 用 SDK 自带 `aapt2 + javac + d8 + apksigner` 直接构建（不依赖 Gradle）。APK 内置：kit 脚本、GMS 三件套、oneroot 套件（`exp` 作为 `libstepx_exp.so` 放 nativeLibraryDir）、SukiSU Nova 管理器。

界面有两个主按钮：**「获取临时 root」**（释放资源 → 安装 SukiSU Nova → 点火）和 **「安装 GMS」**（检查 root → 安装套件 → 后台挂载 GMS → 重启界面，卡里显示实时进度）。辅助：「诊断」「卸载」。

**shell 域的来路（v1.2 起）**：优先 **本机 adb 回环** —— App 内置一个最小 adb 客户端（`AdbClient.java`：CNXN/AUTH/OPEN/WRTE，RSA 密钥自管理），连 `127.0.0.1`/`::1`:5555 上由 `persist.adb.tcp.port` 开出来的 adbd；没有则回退 Shizuku。

**APK 不再负责开机自启**（v1.3.1 起删除了 `BootReceiver` / `AutoService` / `AutoJob` 和 `RECEIVE_BOOT_COMPLETED` / `FOREGROUND_SERVICE` 权限）：自启统一走方案 B 的 Termux，避免两套同时 `kill system_server` 撞车触发 Rescue Party。

一次性前提（需 root 一次）：`adb shell su -c 'sh scripts/device/adb-tcp-enable.sh'`（= `setprop persist.adb.tcp.port 5555` + 重启 adbd；回退 `setprop persist.adb.tcp.port ""`）。

```bash
# 构建（先把二进制放到 app/vendor/，见 app/README.md）
bash app/build.sh      # → dist/StepXKit.apk（约 300 MB）
```

---

## 7. 脚本清单

### 设备端 `scripts/device/`
| 脚本 | 用途 |
| --- | --- |
| `stepx-kit/kit.sh` + `stepx-kit/gms/**` | **一体化方案**（§4.1）；`kit.sh adb-hardening` 收窄 adbd 到回环；`restart_framework` 有 boot 锁 + 已挂载跳过（防 Rescue Party） |
| `stepx-kit/launch.sh` | 脱离会话跑 kit.sh 并镜像日志（Termux / APK 都用它） |
| `adb-tcp-enable.sh` | 一次性开启 `persist.adb.tcp.port=5555`（本机 adb 回环的前提） |
| `dumpboot.sh` | 只读导出启动链分区 |
| `sys-health.sh` | 检查 system_server / zygote / tombstone，判断框架是否在崩溃循环 |
| `ns-diag.sh`、`ovl-*.sh` | mount namespace / overlayfs 探测（结论：本机 overlay 需 tmpfs upper，但逐文件 bind 对 etc 目录不可靠） |
| `gms-probe.sh`、`gms-diag.sh`、`pkg-scan-diag.sh` | GMS 前置条件 / 崩溃原因 / 包扫描诊断 |
| `gapps-install.sh` | 以普通应用安装 GMS 三件套（会因缺 `MANAGE_USERS` 崩，仅留作记录） |
| `gapps-phase-a/b/c.sh` | 早期 overlay 注入实验（**会崩，已被 stepx-kit 取代**） |
| `gbox-remove.sh` | 卸载 GBox 沙箱 |
| `oc-status.sh`、`oc-selinux-probe*.sh` | StepOS 自带 OpenClaw root 服务现状与 zygote 域探测（见 §8） |

### Termux 端 `scripts/termux/`（方案 B）
| 脚本 | 用途 |
| --- | --- |
| `selfroot.sh` | 开机自启主体：原子锁 → adb 回环 → 点火 → 等 75s → `launch.sh gms` → 轮询结果 |
| `boot.sh` | Termux:Boot 钩子，装到 `~/.termux/boot/stepx-selfroot.sh` |

### Mac 端 `scripts/mac/`
| 脚本 | 用途 |
| --- | --- |
| `gms-up.sh` | 常驻/一次性编排：等设备 → 点火 → `kit.sh all` → 通知。`--once` 跑一次 |
| `install-launch-agent.sh` | 把上面装成 LaunchAgent（`com.stepx.gms`），插线自动 |
| `push-kit.sh` | 把 stepx-kit + GMS 包装到 `/data/local/tmp/stepx-kit/` |
| `termux-install.sh` | **方案 B 一键部署**：kit + oneroot + SukiSU Nova + Termux:Boot + boot 脚本 + adb 回环 |
| `gms-cert-refresh.sh` | 强制 GMS 重新向 Google 问 Play 保护机制认证（删缓存 → checkin → 读结论），见 §4.3 |

### Windows 端 `scripts/`（PowerShell）
`adb-run.ps1`、`oneroot-run.ps1`、`dl.ps1`、`fbfetch.ps1`、`abl_check.py` —— 见各脚本注释与 `docs/AGENTS.md`。

---

## 8. 安装包与套件（`packages/`）

方案所需的安装包随仓库分发（`packages/README.md`）：MindTheGapps 16.0.0 三件套（GmsCore 196 MB 因 GitHub 单文件限制切成 3 段，`packages/assemble.sh` 重组）、Google Play 商店、GSF、SukiSU Nova 管理器、oneroot 套件（`exp` 等）。构建 APK 用 `app/build.sh`，推送 GMS 到手机用 `scripts/mac/push-kit.sh`。R8 8.3.37 与 Shizuku api/provider 由 `build.sh` 按需自动下载（不入库）。

Release 另附：`StepXKit.apk`（内置以上全部）、`stepx-kit-gms-mtg.zip`、`sukisu-nova.apk`。

## 9. 研究结论摘要（2026-12-01）

- **原生 GMS 可行**：锁 BL 下用"临时 root + HAL 补丁 + 整目录 bind + MTG + sysconfig"稳定成为 `/system/priv-app`，重启 framework 不再死循环；每次开机重做一次（约 1 分钟）。
- **软重启死循环根因**：vendor audio HAL 运行时重启在 `gsl_spf_ss_state_init` 查 `avs/audio` 保护域失败后放弃（DSP 其实活着）。3 条指令补丁绕过。
- **Rescue Party**：5 分钟内 5 次启动崩溃会强制重启，级别升高会清权限/清数据。调 GMS 时盯着 `logcat -b crash`。
- **App 域点火不可行**：`untrusted_app` 打不开 `/dev/uhid`；OpenClaw 钩子进程（zygote 域）只能 exec `zygote_exec`/`openclaw_exec` 标签的二进制，连 toybox 都不能跑，留作后续。
- **ABL cmdline 注入**（`set-gpu-preemption` / `set-hw-fence-value`）：已回移修复。**DirtyFrag CVE-2026-43284**：本机内核不可利用；CVE-2026-43500 无 AF_RXPC。**CVE-2025-21479 / CVE-2026-21385**：高通 CNA 受影响列表不含 8 Gen 5。**gbl_root_canoe**：首次需格式化 data，有变砖风险，未验证。
- **fastboot 解锁**：ABL 无 `oem unlock`/`unlock-go`/`flashing` 命令。

---

## 10. 免责声明

- 仅用于自有设备的研究与维护。
- 提权脚本会临时修改内核状态（加载 LKM、短暂 permissive），失败时可能触发 panic 并重启。
- 作者不对任何误用、设备损坏或数据丢失负责。
