# StepAOS 1.1.0.0 OTA 分析（2026-12-10）

包：`StepAOS_1.1.0.0_pandora_update.zip`（1,586,174,167 B，md5 `7509696cb1d0937840fdc1937d7ed32d`，与更新器 digest 一致）

## 元数据（META-INF/com/android/metadata）
- pre-build  = `...BQ2A.260122.002-BP2A.250705.008/29`（= 本机当前，incremental 29）
- post-build = `.../33`
- post-aios-version = `Step AOS 1.1.0.0.26001_stable_user_20261208_231108_mp`
- post-security-patch-level = 2026-09-01（当前 2025-12-05）
- ota-type = AB；payload: version 2，minor_version 9（PUFFDIFF/增量）

## 分区改动（manifest 解析）
boot: SOURCE_COPY×689, REPLACE_XZ×48, PUFFDIFF×2
init_boot: SOURCE_COPY×3, REPLACE_XZ×3, PUFFDIFF×2
dtbo / vbmeta / vbmeta_system: REPLACE_XZ / PUFFDIFF
system/product/vendor/system_ext/odm: 大量 REPLACE/REPLACE_XZ/PUFFDIFF
abl/xbl/tz/modem/dsp/vendor_dlkm/system_dlkm…: 均有改动

**目标镜像 sha256 与当前分区不同**：
- boot:      目标 0217ca37… ≠ 当前 d57499a7…
- init_boot: 目标 487aef27… ≠ 当前 e44dd83e…

## 结论
1. 本次 OTA **替换 boot 与 init_boot**（内核在 boot 内，PUFFDIFF 覆盖了内核+ramdisk 区域）→ **内核会变**，`6.12.58-android16-6-g6eb1fd3c6de8-ab29-4k` 之后大概率是 `-ab33-4k`（ab 号与本机 incremental 一致：ab26↔26、ab29↔29）。
2. 因 payload 用 PUFFDIFF（puffin 差分），不能用 payload-dumper-go 直接还原；需 puffin 或等 OTA 后 `uname -r` 确认。
3. 升级后：临时 root 的 exp/ko-syms 需要按新内核重新对齐；`/vendor/lib64/libar-gsl.so` 会更新，kit.sh 的 HAL 字节校验会拒绝旧补丁（安全）。

---

## 更正与最终结论（2026-12-10 23:15）

**更正**：上文"目标镜像 sha256"一节把 protobuf 字段读反（`7`=new_partition_info，`6`=old_partition_info）。正确结果：**boot / init_boot / vendor_boot 都会变**。
交叉验证：手机当前镜像 == 全量包(1.0.2.1) NEW == 增量包 OLD（三者在 boot/init_boot/vendor_boot 上哈希一致），证明解析正确。

### 新 boot 已成功还原
- 工具：`payload-dumper-go` **2.1.0**（`-old <源镜像目录>` 支持增量，含 PUFFDIFF）；1.2.2 不支持。
- 源：全量包解出的 build-29 `boot/init_boot/vendor_boot`（与手机逐字节一致）
- 产物：`stock_images_20261210/ota_1.1.0.0/{boot,init_boot,vendor_boot}.img`，sha256 与 payload 声明完全一致
  - boot `cec2dc14…` / init_boot `9be8294b…` / vendor_boot `27e6623d…`

### 新内核
`6.12.58-android16-6-g6eb1fd3c6de8-ab33-4k`（旧：`…-ab29-4k`）
同一 commit `g6eb1fd3c6de8`、同一编译器、kernel_size 相同（41,232,896），约 127 万字节不同（重新编译）。

### 对 exploit 的影响：**ko-syms 无需修改**
- 260 个符号地址：255 个处机器码完全相同；2 个（`__list_add_valid_or_report`、`__copy_overflow`）前 16 字节相同、仅函数尾部不同；3 个是 .data 变量（不在 Image 文件内）
- 关键数据结构 `init_cred` / `init_task` / `init_user_ns` / `init_pid_ns` 内容一致
- 所有节区偏移零漂移：`linux_banner`、kallsyms token 表、字符串区在新旧内核里位置完全相同
- 结论：**布局未变，ko-syms-nova.txt 可直接用于新内核**（exp 依赖的 CVE 目标 wacom 驱动逻辑不变）

---

## 升级后实测（2026-12-17）

用户已升级。实测结果：
- 系统增量到 **36**（比分析的 33 又新一版，后续还有 OTA）、槽位 `_b`、内核 **`6.12.58-android16-6-g6eb1fd3c6de8-ab36-4k`**、安全补丁 2026-09-01
- 升级重启后 root 重新点火成功（ksu 域、模块加载、Enforcing）
- **`libar-gsl.so` md5 变为 `f805f4e6911d3041c9360bedaac1657f`**（vendor 重建），但 3 个补丁点字节与旧版完全一致 → `kit.sh all` 一次通过（hal_patch / hal_bind / gms_mount / restart_framework 全 OK）
- 6 个挂载恢复、GMS 5 进程、`fatal_count=0`、Play `UPDATED_SYSTEM_APP` 正常
- 结论：**同 commit 重编译的 OTA 不影响本方案**；kit.sh 的字节校验是正确的防线
