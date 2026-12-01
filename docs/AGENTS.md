# AGENTS.md — 本工作区的操作规范

适用范围：`D:\Users\72172074\Desktop\Personal Agent Research` 及其子项目（StepX/no-BL-root 研究、REA、固件工具等）。
最后更新：2026-11-30

## 1. PowerShell + adb 调用规范（必须遵守）

**背景**：本机是 Windows + pwsh。多次因为 PowerShell 在双引号字符串里提前解析了 `$var`、`$(…)`、反引号、`"`、`|`、`(…)`、`{…}`，导致**设备端命令被截断或变形**。典型症状：
`no closing quote`、`su -c` 后半句被当成普通 shell 执行而出现 `Permission denied`、`The term '_text' is not recognized`、uint64 相减溢出成 double 后 `Format specifier is invalid`。

### 规则

1. **设备端命令超过一条简单命令 → 写脚本文件，不内联。**
   用 `write` 工具把设备端逻辑写成本地 `.sh`，再推送执行：
   ```powershell
   & D:\re-tools\adb-run.ps1 -Script D:\re-tools\something.sh          # 以 shell(uid 2000) 执行
   & D:\re-tools\adb-run.ps1 -Script D:\re-tools\something.sh -Su      # 以 root 执行（su -c 'sh …'）
   ```
   禁止在 PowerShell 字符串里内联含 `$`、`"`、反引号、`|`、`$(...)`、`(...)`、`{...}`、`>`、`*` 的 adb 命令。
   唯一允许的内联形式：单个不含特殊字符的命令，如 `adb shell getprop ro.build.fingerprint`。

2. **`su -c` 必须整体包在一层设备 shell 引号里**：`adb shell "su -c 'sh /data/local/tmp/x.sh'"`，引号内部不得再出现双引号。做不到就回到规则 1。

3. **本地 PowerShell 逻辑超过约 5 行，或含循环/函数/正则 → 写成 `.ps1` 文件再 `& file.ps1`**，不要塞进工具调用的内联命令；长任务用 `run_in_background`。

4. **函数/变量不要用单字母或常见别名**（`h`=Get-History、`r`、`ri`、`ac`、`gc`…）。函数名用动词-名词（`To-HexInt`、`Get-DevProp`）。

5. **64 位地址运算**：用 `[System.Numerics.BigInteger]::Parse($hex, [Globalization.NumberStyles]::HexNumber)` 或显式 `[uint64]`；不要对 `[Convert]::ToUInt64()` 的结果直接做减法（PowerShell 会溢出成 double）。十六进制格式化用 `.ToString('x')`，不要对可能是 double 的值用 `{0:x}`。

6. **输出夹带 stderr 噪音**时，用 `-ErrorAction SilentlyContinue` / `2>$null` / `-ErrorVariable` 收集，不要靠反复重试。

7. **工具调用 `description` 用英文短句**（自动审核对含中文的 JSON 偶发失败）。

8. **大目录搜索先收窄再搜**：对 `D:\re-tools\jadx-out` 这类反编译产物，先 `Get-ChildItem <包目录>\sources\com\stepos -Recurse -Filter *.java` 再 `Select-String`；直接对全量目录 grep 会超时。

### 下载与网络

9. 大文件用 `D:\re-tools\dl.ps1 -Url … -Out … [-Segments N] [-ExtractTo dir]`（curl 多段）。GitHub 用 `codeload.github.com`/`raw.githubusercontent.com`；GitHub API 匿名限流（403）时改走 `releases/expanded_assets/<tag>`。`HEAD` 对 `dl.google.com` 不返回 Content-Length，脚本已做范围探测兜底。本机 `curl.exe` 可用但 GitHub 直连较慢（~0.5–5 MB/s），Ghidra 用 8 段、NDK 用单段。

### 设备端（StepX PZ261A / Android 16）已知限制

10. toybox `grep` 不支持 `\s`（用 `[[:space:]]`，或把文件拉回 PC 解析）；`ip`/`tc` 功能有限；`/proc/kallsyms`、`dmesg`、`/dev/block/*` 对 shell 不可读（需 root）。
11. fastboot：**只有 Port 8 口能枚举 ABL fastboot（`18D1:D00D`，绑定老式 androidusb 驱动，只有旧版 `D:\platform-tools-latest-windows\platform-tools\fastboot.exe` 能用）**；Port 10 只能 adb。官方 fastboot 37 只能连 fastbootd（`18D1:4EE0`）。ABL 与 fastbootd 都**不支持 `fetch`**。
12. 系统 OTA 会更换内核构建，使按内核对齐的 exploit/偏移失效；做 OTA 前先核对 `uname -r`。

## 2. 当前研究状态速查（2026-11-30）

- **临时 root 已打通**：CVE-2026-99491（HID wacom UAF）via `StepX-oneroot` 套件 + SukiSU Nova v3.0.0（管理器 `com.sukisu.nova`，模块 653,664 B ↔ `ko-syms-nova.txt`，260 符号与本机内核 `6.12.58-android16-6-g6eb1fd3c6de8-ab26-4k` 完全对齐）。
  - 重跑：`& D:\re-tools\oneroot-run.ps1 -Reboot -Mode real_cred -Back uhid -Cpu 7`（`xattr` 后端与 `tracefs` 模式在本机不可用；每次开机只能点火一次，失败即 PARKED 需重启）。
  - root 为**临时**：重启即失效；不碰任何分区；SELinux 用完自动恢复 Enforcing。
  - 禁止在管理器里"安装到 boot / 直接安装"（BL 锁定，写 init_boot 会变砖）。
- **frp 分区已清零**（备份：`/sdcard/frp-backup/frp_orig.img`、`D:\re-tools\images\frp_orig.img`），用于修复"安装 APK 提示因应用自身权限异常闪退"。
- **已导出**：boot_a/b、vendor_boot_b、init_boot_a/b、dtbo_b、vbmeta_b、abl_a/b、efisp、xbl_a/b、xbl_config、devinfo、misc、`kallsyms.txt`（真实地址）→ `D:\re-tools\images\`、`D:\re-tools\images\bootchain\`。
- **已排除**：ABL cmdline 注入（已回移修复）、DirtyFrag CVE-2026-43284（内核不可利用）/ CVE-2026-43500（无 AF_RXRPC）、CVE-2025-21479 与 CVE-2026-21385（高通受影响列表不含 8 Gen 5）、Dirty Pipe、MTK 系、gbl_root_canoe 作为入口（需 root+解锁/首次格式化）。
- **gbl_root_canoe 离线检查**：本机 ABL 含 `efisp` 加载路径标记，无 Baseband Guard，`efisp` 为空 → 技术可行，但首次仍需格式化 data 且有变砖风险，StepX 未经社区验证。
- **uid 1000 本地服务面**（MCP 8765 / BlobServer 18800 / hooks 18790 / 网关 18789）已审：鉴权过关，无提权。
- **OpenClaw 持久化钩子**：`persist.openclaw.zygote.path` 指向的程序由 root 服务 `openclaw_env` 在开机时以 **root**（zygote 域，capability 含 SYS_ADMIN/SYS_PTRACE/SETUID/DAC_OVERRIDE，无 SYS_MODULE）执行；进程链 `openclaw_env (root) -> chroot -> ubuntu_zygote (root) -> openclaw (system)`。不改分区、可逆。

## 3. 工具与产物索引

| 路径 | 用途 |
|---|---|
| `D:\re-tools\adb-run.ps1` | 推送并执行设备端脚本（规则 1 的统一入口） |
| `D:\re-tools\oneroot-run.ps1` | 重启 → 运行 CVE-2026-99491 提权 → 回显结果 |
| `D:\re-tools\dl.ps1` | 多段下载 + 解压 |
| `D:\re-tools\dumpboot.sh` / `abl_check.py` | 启动链分区只读 dump / ABL 解压与 GBL 标记检查 |
| `D:\re-tools\jadx\`、`D:\re-tools\ghidra\ghidra_12.2_PUBLIC\`、`D:\re-tools\jdk\`（JDK 25）、`D:\re-tools\ndk\android-ndk-r30\` | 逆向与编译工具链 |
| `D:\re-tools\ghidra-scripts\DumpDecomp.java` | Ghidra headless 全函数反编译导出（需 `JAVA_HOME` 指向 JDK 25；JDK 21 不兼容 Ghidra 12.2） |
| `D:\re-tools\jadx-out\`、`D:\re-tools\ghidra-out\` | 反编译产物 |
| `D:\re-tools\incoming\` | 待分析 APK 及其解包资产（oneroot、gbl_root_canoe 源码等） |
| `安装APK.bat` | 绕过 secure-FRP 的 adb 安装脚本 |

## 4. 2026-12-01 状态更新：原生 GMS 已打通

- `scripts/device/stepx-kit/kit.sh`：临时 root 之后一条命令搞定 GMS（HAL 补丁现场生成 + 整目录 bind MTG 三件套 + sysconfig + 重启 framework）。详见 `docs/GMS-SOLUTION.md`。
- 三个根因：① vendor audio HAL 运行时重启在 `gsl_spf_ss_state_init` 放弃 → 3 条指令补丁；② overlayfs+逐文件 bind 让 system_server 读到 0 字节白名单 → 改整目录 bind；③ LiteGapps 白名单包名写错 + 缺 sysconfig 豁免 → 换 MindTheGapps 16 并挂 sysconfig。
- `app/`：StepX Kit APK（纯 Java，aapt2+javac+d8 直接构建），一键：装管理器 → Shizuku 点火 → 套件 → GMS。App 域（untrusted_app）打不开 `/dev/uhid`，点火必须 shell 域（Shizuku 或 adb）。
- Mac：`scripts/mac/install-launch-agent.sh` 插线自动；Windows 仍用 `oneroot-run.ps1` + `adb shell su -c sh kit.sh all`。
- 教训：调试 GMS 期间盯着 `logcat -b crash`，连续 5 次启动崩溃会触发 Rescue Party 强制重启（级别升高会清权限/数据）。
