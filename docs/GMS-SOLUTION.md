# StepX Neo（PZ261A）临时 root + GMS —— 最终方案（2026-12-01）

系统：StepAOS 1.0.2.0.26001（build `…/26`，2026-11-25）　内核 `6.12.58-android16-6-g6eb1fd3c6de8-ab26-4k`　BL：locked / green

## 现状

开机后把手机插到 Mac 上，**全自动**：点火 → audio HAL 补丁 → 挂载 MindTheGapps 三件套 → 重启 framework → GMS 就绪。实测从插线到 Play 商店可用约 2 分钟，零异常。
- Mac 侧：`~/Library/LaunchAgents/com.stepx.gms.plist` → 常驻运行 [gms-up.sh](gms-up.sh)（日志 [gms-up.log](gms-up.log)）
- 手机侧：`/data/local/tmp/oneroot/one.sh`（点火）、`/data/local/tmp/gms-boot-root.sh`（root 后的一切，日志 `/data/local/tmp/gms-boot.log`）
- 卸载自动化：`launchctl bootout gui/$(id -u)/com.stepx.gms && rm ~/Library/LaunchAgents/com.stepx.gms.plist`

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
- 点火成功率不是 100%（受屏幕触摸/slab 布局影响）。失败时 `one.sh` 返回 `NEED_REBOOT`，LaunchAgent 会弹通知，重启手机再插线即可。
- 点火期间**别碰屏幕**。
- 解锁 BL 不通：这台 ABL 没有 `oem unlock` 命令（`unknown command`），OEM 解锁开关是摆设。
- 11 月相册备份在 [phone_backup_20261130/](phone_backup_20261130/)；两槽位原厂镜像在 [stock_images_20261130/](stock_images_20261130/)。
- 仍然成立的结论：Rescue Party 会在 5 分钟内 5 次启动崩溃后重启手机，级别高了会清权限/数据。以后调 GMS 时盯着 `logcat -b crash`，别让它循环。
