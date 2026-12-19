# StepX Neo（PZ261A）临时 root + GMS —— 最终方案（2026-12-01）

系统：StepAOS 1.0.2.0.26001（build `…/26`，2026-11-25）　内核 `6.12.58-android16-6-g6eb1fd3c6de8-ab26-4k`　BL：locked / green

## 现状

开机后把手机插到 Mac 上，**全自动**：点火 → audio HAL 补丁 → 挂载 MindTheGapps 三件套 → 重启 framework → GMS 就绪。实测从插线到 Play 商店可用约 2 分钟，零异常。
- Mac 侧：`~/Library/LaunchAgents/com.stepx.gms.plist` → 常驻运行 [gms-up.sh](gms-up.sh)（日志 [gms-up.log](gms-up.log)）
- 手机侧：`/data/local/tmp/oneroot/one.sh`（点火）、`/data/local/tmp/gms-boot-root.sh`（root 后的一切，日志 `/data/local/tmp/gms-boot.log`）
- 卸载自动化：`launchctl bootout gui/$(id -u)/com.stepx.gms && rm ~/Library/LaunchAgents/com.stepx.gms.plist`

## 12-01 晚：不需要电脑的手机自启（本机 adb 回环）

软重启的连锁反应在**开机后立刻、没人用相机/播视频时**做基本无感（10 月 Termux:Boot + DFRoot 自启就是这个时机）。现在也能全自动：
- 一次性（需 root）：`setprop persist.adb.tcp.port 5555`（[scripts/device/adb-tcp-enable.sh](../scripts/device/adb-tcp-enable.sh)）→ 每次开机 adbd 监听 TCP。
- StepX Kit v1.2 内置最小 adb 客户端（[AdbClient.java](../app/src/com/alliskyline/stepxkit/AdbClient.java)），BOOT_COMPLETED 后 45s 自己连 `::1`/`127.0.0.1`:5555 拿 shell → 点火 → `kit.sh all`。首次连接弹「允许 USB 调试？」勾一律允许。
- `kit.sh gms/all` 末尾 `adb-hardening` 把 adbd 收窄到 `[::1]:5555`（非 persist，每次开机自动重设）。
- 手机端跑 `kit.sh` 必须 `setsid nohup` 脱离 App（软重启会杀掉 App → 回环连接断 → adbd 掐掉脚本），12-02 修复；之前表现为 kit.log 停在 `gms_mount=ok`、三件套 `enabled=2`、启动器没有 Play 商店。现在 `pm enable` 在 kill 之前就做。
- 真正"不软重启装整套 GMS"没有可行方案（用户应用形态被 Play 商店 `getUserCount()`→MANAGE_USERS 否决），见工作区 `GMS-免软重启方案评估-20261201.md`。

## 今晚解决了三个真正的根因

### 1. 软重启死循环 —— audio HAL 不能在运行时重启（vendor bug）
`kill system_server` → zygote 重启 → onrestart 重启 audioserver → onrestart 重启 `vendor.audio-hal-aidl` → 新 HAL 的 `gsl_init` 在 `ar_osal_servreg_get_domainlist("avs/audio")` 处失败（-131）→ `agmservice` 注册失败 → abort → 循环；同时 StepOS 的 `StepOSAudioServiceImpl.init()` 在 AudioService 构造函数里同步等 HAL → system_server 主线程阻塞 60s → Watchdog 杀 → 死循环。

但反编译 `libar-gsl.so` 发现：`gsl_init` 里在它之前的 `gsl_do_spf_readiness_check`/`gsl_send_spf_satellite_info`（真正和 DSP 通信）**都成功了**，DSP 侧 SPF 活着（`agm_memlog_init` 报 EALREADY = 旧队列还在）。是 HAL 自己放弃得太早。

**补丁**（[halpatch/libar-gsl-patched.so](halpatch/)，3 条指令，文件偏移 = VMA）：
```
0x326e0  b.ne 0x32760  → nop          # 第一次 get_domainlist 失败不再跳走
0x326e4  ldr w8,[sp,#0xc] → mov w8,#1 # 域数量强制为 1（遍历一条全零条目，strcmp 全不匹配，安全跳过）
0x32714  cbz w0,0x327b8 → b 0x327b8   # 第二次失败也走成功分支：servreg_handle_list 正常 calloc
```
用法：`mount --bind /data/local/tmp/halpatch/libar-gsl-patched.so /vendor/lib64/libar-gsl.so`（纯内存，重启即还原；标签需 `u:object_r:vendor_file:s0`）。补丁后 HAL 可任意重启，软重启彻底正常。

### 2. GMS 挂载方式 —— overlayfs + 逐文件 bind 对 etc/permissions 不可靠
LiteGapps 的 `mount-gms.sh` 用 overlayfs（tmpfs upper + 0 字节占位 + 逐文件 bind）。APK 能被 PMS 看到，但 **system_server 重启后读到的白名单 XML 是 0 字节占位文件** → Android 16 的 `AppIdPermissionPolicy` 在 `systemReady` 直接抛 `IllegalStateException: Signature|privileged permissions not in privileged permission allowlist` → 启动崩溃 → 连续 5 次触发 **Rescue Party 强制重启**（`bootreason=reboot,rescueparty`；本次只重启未清数据，但继续下去会清权限/清数据）。
**改用 10 月的整目录 bind mount**：复制原目录到 /data → 合入 Google 文件 → `chcon system_file` → `mount --bind` 整个目录。这就是 [mount-gms-mtg.sh](mount-gms-mtg.sh)。

### 2b. Play 商店反复闪退 —— 必须同时挂载 /product/etc/sysconfig
`SecurityException: Starting FGS with type systemExempted ... requires any of [SCHEDULE_EXACT_ALARM, USE_EXACT_ALARM, android:activate_vpn]`。Play 商店 45.x 的 DownloadService/VpaService 是 `systemExempted` 前台服务，但它不申请任何精确闹钟权限。AOSP 的 `ActiveServices.SystemExemptedFgsTypePermission` 会先问 `AppRestrictionController.getPotentialSystemExemptionReason()`，其中 `isExemptedFromSysConfig(pkg)` 读的是 sysconfig 的豁免名单——MindTheGapps 的 `google.xml` 里有 `<allow-in-power-save-except-idle package="com.android.vending"/>`。只挂 priv-app + etc/permissions 不挂 sysconfig，ARC 返回 DENIED → 退化为权限检查 → 崩。挂上 `/product/etc/sysconfig`（+`default-permissions`）即解。`appops set ... SCHEDULE_EXACT_ALARM` 对未声明该权限的包无效，不要往那个方向试。

### 3. GMS 包本身 —— LiteGapps A16 的白名单有 bug
`privapp-permissions-com.google.android.vending.xml` 里 `package="com.google.android.vending"`，真实包名是 `com.android.vending` → 整份白名单挂在不存在的包下。gms 白名单也缺 115 条。
**换成 MindTheGapps 16.0.0 三件套**（就是 10 月用的那个包，白名单由 APK 清单自动生成；11/25 在这台机器上通过过同一个检查）。文件在 `/data/local/tmp/gmsmtg/pkg/`，Mac 侧 [ksugms/](ksugms/)、`google_gms_v1.zip`。

## 顺手修的
- toolkit `one.sh` 默认 `tracefs`+`xattr` 三次全败，改 `real_cred`+`uhid` 后四次首火即中（各 4 秒）。已改手机上的默认值（备份 `one.sh.bak_20261130`）。
- 旧的 `gms_core_trio` 模块已 `ksud module disable`，`/data/local/tmp/rescan-gms.sh` 已加 build 守卫。

## 注意事项
- **12-01 晚补充**：软重启（`kill system_server`）的连锁反应是结构性的（zygote 原生 SIGCHLD 处理器自杀 → onrestart 重启 audioserver/cameraserver/media/netd/wificond），不能消灭；"不软重启装整套 GMS"**没有可行方案**——用户应用形态早在 11-30 就实测过（README §6 `gapps-install.sh`），Play 商店 `MainActivity` 调 `UserManager.getUserCount()`（需 MANAGE_USERS/CREATE_USERS，均不可授予）启动即崩，StepOS EMS 记录 `EMS_JE@1796028957583` / `EMS_JE@1796051171376` 为证。能做的只有把软重启做到开机后、解锁前（Mac LaunchAgent 需先修 TCC）。完整评估见工作区根目录 `GMS-免软重启方案评估-20261201.md`。
- Mac 侧 LaunchAgent 因 TCC（"桌面文件夹"权限）一直 `Operation not permitted`，需要把 `scripts/mac/gms-up.sh` 移出 ~/Desktop 或给 bash Full Disk Access。
- 点火成功率不是 100%（受屏幕触摸/slab 布局影响）。失败时 `one.sh` 返回 `NEED_REBOOT`，LaunchAgent 会弹通知，重启手机再插线即可。
- 点火期间**别碰屏幕**。
- 解锁 BL 不通：这台 ABL 没有 `oem unlock` 命令（`unknown command`），OEM 解锁开关是摆设。
- 11 月相册备份在 [phone_backup_20261130/](phone_backup_20261130/)；两槽位原厂镜像在 [stock_images_20261130/](stock_images_20261130/)。
- 仍然成立的结论：Rescue Party 会在 5 分钟内 5 次启动崩溃后重启手机，级别高了会清权限/数据。以后调 GMS 时盯着 `logcat -b crash`，别让它循环。

## 12-02 / 12-03：手机端自启与 Rescue Party

- **Termux 自启成为主路径（方案 B）**：Termux:Boot → `scripts/termux/selfroot.sh` → 本机 adb 回环拿 shell → 点火 → `launch.sh gms`。不受 StepOS 自启动白名单管辖，不需要 StepX Kit APK。首次部署 `scripts/mac/termux-install.sh`。
- **Rescue Party 实测触发过**：framework 重启会把 Termux / StepX Kit 杀掉 → BOOT_COMPLETED 重播 → 自启脚本第二次运行 → 再 `kill system_server`。累计几次后弹"恢复出厂 / 再试一次"。修法两层：`selfroot.sh` 按 boot_id `mkdir` 原子锁（`-f` 检查在并行启动下有竞态）；`kit.sh restart_framework` 自己也有 boot 锁 + "GMS 已挂载则跳过"。两层都在设备上验证过（`pidof system_server` 不变）。
- **`kit.sh gms` 现在是幂等 no-op**（同一次开机重复调用安全），`gms_mount` 不再依赖 `work/.done`（重启后 bind 仍在但 `.done` 可能缺）。
- **运行时权限缺失会让 Play 判未认证**：MindTheGapps 的 `default-permissions` 只在 PMS 首扫时应用，GMS/Play 一旦成为 `/data/app` 的 UPDATED_SYSTEM_APP 就不再应用 → GET_ACCOUNTS / READ_PHONE_STATE / POST_NOTIFICATIONS 全缺（实测 gms 只授了 0 个，补授后 128 个）。`kit.sh grant-perms` 按"已声明的运行时权限"逐个 `pm grant`，已并入 `gms`/`all` 流程。
- **StepOSFreeze 会冻结 Termux / Termux:Boot / 代理**，表现为自启链路卡死、checkin 发不出去。`kit.sh freeze-exempt` 从系统默认配置生成 `/data/system/freeze/freeze_config.json` 并追加 skip 列表，同时 `dumpsys activity freeze whiteAdd` 立即生效。
- **Play 保护机制认证**：侧载 GMS 不在 Google 认证库，需注册 GSF ID（gservices 里的 `android_id`，不是 SSAID）。结论由 checkin 下发且带有效期（实测 75 天），不删缓存只 `CHECKIN_NOW` 不会重新问；`scripts/mac/gms-cert-refresh.sh` 一条命令强刷。另一个坑：每次重启后挂载消失，PMS 开机扫到"系统包不见了"会**清掉三件套的 /data 数据**（`pm_critical_info: System package ... no longer exists; its data will be wiped`）→ 账号和 GSF ID 全丢。GMS/Play 自更新到 `/data/app` 并记为 `<updated-package>` 后才不再被清。
- **网络**：checkin 走 `android.googleapis.com:443`，节点对 Google 域名 TLS 握手失败时表现为 `GetToken failed ... NetworkError` + `SSLHandshakeException: connection closed`，`CHECKIN_NOW` 看似成功实则 FAILURE。先用 `toybox nc -z -w 8 android.googleapis.com 443` 以 GMS 的 uid 测。

## 12-03：OTA 推到 ab29 内核后 root 失效 —— 其实不用重新适配

**现象**：StepOS 更新器（`com.stepos.update`）后台自动下载了 StepAOS 1.0.2.1（`upgrade_type=ota_auto_upgrade`），重启后内核从 `ab26-4k` 变成 `ab29-4k`，`one.sh` 报 `ERR=kernel_mismatch`，Termux 自启随之失效。

**调查**（无 root 下做的）：
- `/proc/config.gz` 对 shell 可读 → 拿到 ab29 的内核 .config
- 11-30 导出的 `boot_a.img` 是 ab21 的，`vmlinux-to-elf` 从中恢复 128,099 个 kallsyms 符号
- ab21 .config vs ab29 .config：**8069 行 0 差异**
- ab21 符号 vs ab26 profile：**ko-syms 260/260、profile `sym_*` 全部一致**

**结论**：`abNN` 只是 Android 内核构建的 ABI 计数器，git commit（`g6eb1fd3c6de8`）不变则代码布局不变。符号地址完全沿用，只需把 profile 和 ko-syms 头里的 release 字符串改到当前值。实测改完点火一次成功（`PATCHED=260 MISSING=0`，`finit_module=0`，`ksu ready`）。

**修法**：`one.sh` 的守卫从"逐字匹配 release"改为"校验系列"（`6.12.58-android16-6-g6eb1fd3c6de8-ab*-4k`）。命中已验证系列时自动把三个头的 release 改写成 `uname -r`；系列外（真的换了内核）仍然 `ERR=kernel_unverified_family` 拒绝，要求从 boot.img 重新提取符号。exp 自身的三层校验（`syms_release` / `PATCHED=n MISSING=0` / KCFI hash）是最终防线。

**顺手**：关掉 StepOS 自动更新（更新器 → 右上「更新设置」），否则每次 OTA 都要重走一遍（哪怕现在只是改字符串）。

**拿不到 boot.img 时的验证路径**：`/proc/config.gz` + 历史 `boot.img` 的 kallsyms 对比，可以在不 root 的情况下判断"符号是否可能变了"——config 相同 + git commit 相同 = 几乎必然相同。真正确认还是得点火一次看 `MISSING=0`。



## 5. OTA 升级兼容性（2026-12-17 实测）

升级到 Step AOS 1.1.0.0+（内核 ab29→ab33→ab36，同 commit `g6eb1fd3c6de8` 重编译）之后：

- **临时 root 不受影响**：新旧内核 260 个 ko-syms 符号地址处机器码实质相同、节区偏移零漂移（用全量包 build-29 + 增量包还原出 ab33 boot 验证）。点火照常。
- **HAL 补丁**：`libar-gsl.so` md5 会变（`7b4065ce…` → `f805f4e6…`），但 3 个补丁点字节不变。`kit.sh hal-patch` 的字节校验通过后照常打补丁。若未来某次 OTA 真的改了代码布局，校验会拒绝打补丁（安全，不会变砖），需要重新定位。
- **流程**：升级重启 → 重新点火 → `kit.sh all` → GMS 恢复。数据应用形式的 GMS 三件套（`UPDATED_SYSTEM_APP`）在系统底座挂载后自动重新生效。
- OTA 分析细节（payload 结构、哈希比对方法、PUFFDIFF 还原）见工作区 `ota/1.1.0.0-分析.md`。

## 6. 弹窗透明穿透（图层错乱）排查（2026-12-19）

**症状**：所有应用的弹窗背景缺失，下层界面内容穿透到弹窗里（对话框"透明"），但弹窗文字/按钮本身渲染正常；SystemUI 通知面板/锁屏的模糊不受影响。

**根因**：全局设置 `disable_window_blurs=1`（StepOS Settings 自带的开关，写入 Settings.Global）。WMS 读到它后不再为应用窗口创建 blur backdrop，而 StepOS 的对话框样式没有透明度回退 → 直接透出下层内容。这是 ROM 层设置，与本仓库的 GMS 挂载方案无关（挂载只动 priv-app 目录和权限 XML）。

**修复**：
```bash
adb shell settings delete global disable_window_blurs
# （如存在）adb shell settings delete global disable_blurs
```
已开启的弹窗不会实时恢复，重新触发一次即可。设置页里对应的开关大概率在 显示/特效 或 省电/性能 相关选项（"窗口模糊效果"之类），如果 OTA 或模式切换后又变 1，删一次即可。

**排查方法备忘**（快速定位同类问题）：
1. `settings list global | grep -iE 'blur'` / `getprop | grep -i blur`
2. 对照测试：SystemUI 的 blur 正常（通知面板/锁屏）而应用弹窗 backdrop 缺失 → WMS 层开关问题，不是 SF/GPU 问题
3. 用系统权限对话框做复现载体（设置里关一个权限开关即可触发提示弹窗），A/B 验证
