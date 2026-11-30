# stepx-pz261a-toolkit

StepX PZ261A（STEPX Neo，代号 `pandora`，平台 `canoe`，SoC SM8845 / Snapdragon 8 Gen 5，Android 16）的**临时 root** 取得与设备研究脚本集合。

本仓库只包含脚本与文档，**不包含**任何 exploit 二进制、内核模块、boot 镜像、kallsyms 或 APK 资产。

> 用途：在**自己拥有**的设备上做安全研究、设备维护与取证导出。请勿用于未授权设备。

---

## 1. 设备与前提

| 项目 | 值 |
| --- | --- |
| 型号 / 代号 | PZ261A / pandora |
| 平台 / SoC | canoe / SM8845（Snapdragon 8 Gen 5），Adreno 829 |
| 系统 | Android 16（SDK 36），StepOS |
| 构建 | `BQ2A.260122.002-BP2A.250705.008`，安全补丁 2025-12-05 |
| 内核 | `6.12.58-android16-6-g6eb1fd3c6de8-ab26-4k`（GKI android16-6.12，4K 页） |
| Bootloader | 已锁（`ro.boot.flash.locked=1`，verifiedbootstate=green，AVB 强制） |
| adb 序列号 | `ZYPZ261A01M68R0002G`（脚本内可改） |

**关键约束**

- 分区受 AVB/dm-verity 保护，改 `/system`、`/product`、`boot` 等会变砖，不要尝试。
- 本方案取得的 root 是**临时**的：只对当前这一次开机有效，重启即失效，需要重跑。
- 只有 **Port 8** 这个 USB 口能枚举 ABL fastboot（`18D1:D00D`，绑定老式 `androidusb` 驱动，必须用旧版 fastboot）；官方 fastboot 只能连 fastbootd（`18D1:4EE0`）。ABL 与 fastbootd 都不支持 `fetch`。

---

## 2. 临时 root 方案

利用 **CVE-2026-99491**（HID wacom 驱动 `wacom_intuos_pad` 的 UAF，`CONFIG_HID_WACOM=y` 内建），通过 `/dev/uhid` 虚拟 Wacom 设备触发，取得内核读写后用 forged cred + permissive 窗口加载 **KernelSU LKM**（SukiSU Nova v3.0.0 管理器自带 `android16-6.12_kernelsu.ko`，653,664 B，与 `ko-syms-nova.txt` 的 260 个符号精确对齐）。

一次成功后的状态：

- `su` 可用（`uid=0 context=u:r:ksu:s0`），内核模块 `kernelsu` live
- SELinux 在提权窗口内临时关闭，收尾自动恢复 **Enforcing**
- 不写任何分区；重启后一切复原

**成功率约 30%**，失败点通常是 `oracle miss: target slot not our skb`（SLUB 抢槽失败）。每次失败后 exp 会 PARKED，**必须重启再试**。

### 使用

```powershell
# 重启后重新获取 root（spray 后端必须用 uhid；xattr 与 tracefs 模式在本机无效）
& .\scripts\oneroot-run.ps1 -Mode real_cred -Back uhid -Cpu 7
# 需要先重启再执行时加 -Reboot
& .\scripts\oneroot-run.ps1 -Reboot -Mode real_cred -Back uhid -Cpu 7
```

前置条件：设备上需安装 **SukiSU Nova**（`com.sukisu.nova`，提供 ksud 与内嵌 LKM），并把 oneroot 套件（`exp`、`profile.json`、`ko-syms-*.txt`、`one.sh`、`prepko.sh`、`finish.sh`、`fix.sh`）解包到 `/data/local/tmp/oneroot/`。套件本身不在本仓库。

---

## 3. 脚本清单

### PC 端（PowerShell）

| 脚本 | 用途 |
| --- | --- |
| `scripts/adb-run.ps1` | 把本地 `.sh` 推到设备并执行（uid 2000 或 `-Su` 以 root）。**所有复杂设备命令都走它**，避免 PowerShell 引号把命令拆坏 |
| `scripts/oneroot-run.ps1` | 重启 → 运行提权 → 回显结果；参数可调 spray 后端 / CPU / 数量 |
| `scripts/dl.ps1` | 多段并行下载 + 解压（curl 实现）；GitHub 大文件下载用 |
| `scripts/fbfetch.ps1` | 用 legacy `AdbWinApi.dll` 直接说 fastboot `fetch:` 协议的实验脚本（本机 ABL 不支持 fetch，留作参考） |
| `scripts/abl_check.py` | 扫描 ABL 的 LZMA 块并检查 `efisp` / `locked` / `unlocked` 等标记（gbl 路线可行性判断） |

### 设备端（`scripts/device/*.sh`）

| 脚本 | 用途 |
| --- | --- |
| `dumpboot.sh` | 只读导出启动链分区（abl / efisp / xbl / devinfo / misc 等） |
| `sys-health.sh` | 检查 system_server / zygote / tombstone，判断框架是否在崩溃循环 |
| `ns-diag.sh` | 检查 mount namespace、overlay 是否在全局命名空间、包路径 |
| `ovl-probe.sh` / `ovl-diag.sh` / `ovl-test2.sh` | overlayfs 可行性探测（本机 f2fs 是 case-insensitive capable，upper 必须放 tmpfs） |
| `gms-probe.sh` | GMS 前置条件探测（权限白名单、包状态、空间） |
| `gbox-remove.sh` | 卸载 GBox 及其 overlay |
| `gapps-install.sh` | 以普通应用安装 GMS 三件套并授予运行时权限 |
| `gapps-phase-a/b/c.sh` | 通过 overlayfs 把 GApps 注入 `/product`、`/system_ext` 成为 priv-app 的三阶段实验（**结论：会导致 system_server 崩溃循环，勿在主力机上重试**） |
| `gms-diag.sh` / `pkg-scan-diag.sh` | GMS 崩溃原因、包扫描状态诊断 |
| `oc-status.sh` | OpenClaw root 服务现状（属性、rootfs 挂载、端口） |
| `oc-selinux-probe*.sh` | 探测 zygote 域能否访问 `/dev/uhid`（持久化方案的前置验证） |

---

## 4. 研究结论摘要

- **ABL cmdline 注入**（`set-gpu-preemption` / `set-hw-fence-value`）：本机 ABL 已回移修复，返回 `Value must be 1 or 0`。
- **DirtyFrag CVE-2026-43284**：本机内核不可利用（`XfrmInStateProtoError` 证明 ESP 解密路径在工作，但文件页未被改写）；RxRPC 分支 `CVE-2026-43500` 因 `CONFIG_AF_RXRPC` 未启用而不可达。
- **CVE-2025-21479（Adreno）/ CVE-2026-21385（Display）**：高通 CNA 受影响列表不含 Snapdragon 8 Gen 5。
- **gbl_root_canoe**：本机 ABL 含 `efisp` 加载标记、无 Baseband Guard，但首次仍需格式化 data，且有变砖风险，StepX 未经社区验证。
- **原生 GMS**：锁 BL 下无法成为 `/system/priv-app`（overlay + 框架重启会崩），普通应用安装则因缺少 `MANAGE_USERS/CREATE_USERS` 崩溃。可行替代是 GBox（沙箱）或解锁 BL 后 systemless GApps。

---

## 5. 免责声明

- 仅用于自有设备的研究与维护。
- 提权脚本会临时修改内核状态（加载 LKM、短暂 permissive），失败时可能触发 panic 并重启。
- 作者不对任何误用、设备损坏或数据丢失负责。
