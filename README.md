# stepx-pz261a-toolkit

StepX PZ261A（STEPX Neo，代号 `pandora`，平台 `canoe`，SoC SM8845 / Snapdragon 8 Gen 5，Android 16）的**临时 root + 原生 GMS** 一体化方案与设备研究脚本。

本仓库只包含脚本、源码与文档，**不包含**任何 exploit 二进制、内核模块、boot 镜像、kallsyms 或 APK 资产（见 §7 的获取方式）。

> 用途：在**自己拥有**的设备上做安全研究、设备维护与取证导出。请勿用于未授权设备。

---

## 1. 设备与前提

| 项目 | 值 |
| --- | --- |
| 型号 / 代号 | PZ261A / pandora |
| 平台 / SoC | canoe / SM8845（Snapdragon 8 Gen 5），Adreno 829 |
| 系统 | Android 16（SDK 36），StepOS |
| 构建 | `BQ2A.260122.002-BP2A.250705.008/26`（2026-11-25 OTA 后） |
| 内核 | `6.12.58-android16-6-g6eb1fd3c6de8-ab26-4k`（GKI android16-6.12，4K 页） |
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

三条 root 来路，任选其一：

| 方式 | 适用 | 自动化 |
| --- | --- | --- |
| **手机上 StepX Kit APK → 「一键完成」** | 无电脑。需要 Shizuku（无线调试启动）提供 shell 域 | 半自动（Shizuku 每次开机需手动启动） |
| **Mac 插 USB** | 有 Mac。LaunchAgent 常驻，插线即自动：点火 → GMS | **全自动**（`scripts/mac/`） |
| **Windows / 任意 adb** | `oneroot-run.ps1` 或手动 `adb shell sh kit.sh all` | 手动 |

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

---

## 5. StepX Kit APK（手机端一键）

`app/`：纯 Java、framework-only、无 AndroidX，`app/build.sh` 用 SDK 自带 `aapt2 + javac + d8 + apksigner` 直接构建（不依赖 Gradle）。APK 内置：kit 脚本、GMS 三件套、oneroot 套件（`exp` 作为 `libstepx_exp.so` 放 nativeLibraryDir）、SukiSU Nova 管理器。

界面只有一个主按钮 **「一键完成」**：释放资源 → 安装 SukiSU Nova（Shizuku 静默 `pm install`，或系统安装器）→ 点火（经 Shizuku 以 shell 域运行 oneroot，等价电脑 adb；App 自身域打不开 `/dev/uhid`，已实测）→ `install.sh` + `kit.sh gms`。辅助：「只做 GMS（已有 root）」「诊断」「卸载」。开机自启：BOOT_COMPLETED 时若已有 root 自动 `kit.sh gms`。

```bash
# 构建（先把二进制放到 app/vendor/，见 app/README.md）
bash app/build.sh      # → dist/StepXKit.apk（约 300 MB）
```

---

## 6. 脚本清单

### 设备端 `scripts/device/`
| 脚本 | 用途 |
| --- | --- |
| `stepx-kit/kit.sh` + `stepx-kit/gms/**` | **一体化方案**（§4.1） |
| `dumpboot.sh` | 只读导出启动链分区 |
| `sys-health.sh` | 检查 system_server / zygote / tombstone，判断框架是否在崩溃循环 |
| `ns-diag.sh`、`ovl-*.sh` | mount namespace / overlayfs 探测（结论：本机 overlay 需 tmpfs upper，但逐文件 bind 对 etc 目录不可靠） |
| `gms-probe.sh`、`gms-diag.sh`、`pkg-scan-diag.sh` | GMS 前置条件 / 崩溃原因 / 包扫描诊断 |
| `gapps-install.sh` | 以普通应用安装 GMS 三件套（会因缺 `MANAGE_USERS` 崩，仅留作记录） |
| `gapps-phase-a/b/c.sh` | 早期 overlay 注入实验（**会崩，已被 stepx-kit 取代**） |
| `gbox-remove.sh` | 卸载 GBox 沙箱 |
| `oc-status.sh`、`oc-selinux-probe*.sh` | StepOS 自带 OpenClaw root 服务现状与 zygote 域探测（见 §8） |

### Mac 端 `scripts/mac/`
| 脚本 | 用途 |
| --- | --- |
| `gms-up.sh` | 常驻/一次性编排：等设备 → 点火 → `kit.sh all` → 通知。`--once` 跑一次 |
| `install-launch-agent.sh` | 把上面装成 LaunchAgent（`com.stepx.gms`），插线自动 |
| `push-kit.sh` | 把 stepx-kit + GMS 包装到 `/data/local/tmp/stepx-kit/` |

### Windows 端 `scripts/`（PowerShell）
`adb-run.ps1`、`oneroot-run.ps1`、`dl.ps1`、`fbfetch.ps1`、`abl_check.py` —— 见各脚本注释与 `docs/AGENTS.md`。

---

## 7. 二进制获取（不入库）

| 文件 | 来源 | 放到 |
| --- | --- | --- |
| MindTheGapps 16.0.0 arm64（2026-10-23）三件套 | MindTheGapps 发布包，取 `GmsCore.apk`、`Phonesky.apk`、`GoogleServicesFramework.apk`；或本仓库 Release 的 `stepx-kit-gms-mtg.zip` | `app/vendor/gms/product/priv-app/…`、`app/vendor/gms/system_ext/priv-app/…`（或解压到 `/data/local/tmp/stepx-kit/gms/`） |
| SukiSU Nova v3.0.0 管理器 | SukiSU Nova Releases（`sukisu-nova.apk`） | `app/vendor/sukisu-nova.apk` |
| oneroot 套件（`exp` 等） | 自己的提权套件 | `app/vendor/oneroot/` |
| Shizuku api/provider 13.1.5 | Maven Central（build.sh 自动下载） | `app/libs/` |
| R8/D8 8.3.37 | Google Maven（build.sh 自动下载；SDK 33 的 d8 处理 Shizuku 会 NPE） | `app/vendor/r8/r8.jar` |

---

## 8. 研究结论摘要（2026-12-01）

- **原生 GMS 可行**：锁 BL 下用"临时 root + HAL 补丁 + 整目录 bind + MTG + sysconfig"稳定成为 `/system/priv-app`，重启 framework 不再死循环；每次开机重做一次（约 1 分钟）。
- **软重启死循环根因**：vendor audio HAL 运行时重启在 `gsl_spf_ss_state_init` 查 `avs/audio` 保护域失败后放弃（DSP 其实活着）。3 条指令补丁绕过。
- **Rescue Party**：5 分钟内 5 次启动崩溃会强制重启，级别升高会清权限/清数据。调 GMS 时盯着 `logcat -b crash`。
- **App 域点火不可行**：`untrusted_app` 打不开 `/dev/uhid`；OpenClaw 钩子进程（zygote 域）只能 exec `zygote_exec`/`openclaw_exec` 标签的二进制，连 toybox 都不能跑，留作后续。
- **ABL cmdline 注入**（`set-gpu-preemption` / `set-hw-fence-value`）：已回移修复。**DirtyFrag CVE-2026-43284**：本机内核不可利用；CVE-2026-43500 无 AF_RXPC。**CVE-2025-21479 / CVE-2026-21385**：高通 CNA 受影响列表不含 8 Gen 5。**gbl_root_canoe**：首次需格式化 data，有变砖风险，未验证。
- **fastboot 解锁**：ABL 无 `oem unlock`/`unlock-go`/`flashing` 命令。

---

## 9. 免责声明

- 仅用于自有设备的研究与维护。
- 提权脚本会临时修改内核状态（加载 LKM、短暂 permissive），失败时可能触发 panic 并重启。
- 作者不对任何误用、设备损坏或数据丢失负责。
