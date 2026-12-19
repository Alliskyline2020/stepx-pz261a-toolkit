#!/system/bin/sh
# stepx-kit —— StepX PZ261A 临时 root 之后的 GMS 一体化脚本（在手机上以 root 运行）
# HAL 补丁只属于 GMS 流程：它存在的唯一原因是挂载 GMS 要 kill system_server（zygote 重启 → audioserver 重启
# → audio HAL 运行时重启死循环），不软重启就不需要；相机那边没有二进制补丁，只是 warmup 消耗一次 abort。
#
#   sh kit.sh status             查看 root / HAL 补丁 / GMS 挂载 / 包 / 进程 / DNS 状态
#   sh kit.sh hal-patch          用本机 /vendor/lib64/libar-gsl.so 现场生成 HAL 补丁库（逐字节校验）
#   sh kit.sh hal-bind           把补丁库 bind 到 /vendor/lib64/libar-gsl.so（内存，重启还原）
#   sh kit.sh gms-mount          MindTheGapps 三件套 + sysconfig 整目录 bind mount
#   sh kit.sh gms-umount         卸掉上面这些 bind
#   sh kit.sh restart-framework  kill system_server 让 PMS 重扫（需要 HAL 补丁，否则必死循环）
#                                重启后自动等 PMS 就绪 + 预热相机（避免首次打开相机 HAL abort）
#   sh kit.sh warmup             单独预热相机（消耗掉 cameraserver 的首次 QMI 握手）
#   sh kit.sh gms                hal-bind + gms-mount + restart-framework + 启用三件套
#   sh kit.sh all                hal-patch + gms
#   sh kit.sh uninstall          gms-umount + 删除 /data/local/tmp/stepx-kit
#   sh kit.sh adb-hardening      把 adbd 的 TCP 监听收窄到 IPv6 回环（配合 persist.adb.tcp.port 的本机 adb 回环）
#   sh kit.sh grant-perms        给三件套补授已声明的运行时权限（UPDATED_SYSTEM_APP 不会被 default-permissions 重新应用）
#   sh kit.sh freeze-exempt      StepOSFreeze 豁免（Termux / microG / boot trigger 被冻结会让自启链路卡死）
#
# 设计约束：
#   * 只做 bind mount（内存），不写任何分区；重启后全部还原
#   * HAL 补丁前校验原始字节，补丁后校验 md5，OTA 换库则拒绝
#   * 幂等：重复执行安全；所有输出 KEY=VALUE 便于 APK 解析
set -u
KIT=$(cd "$(dirname "$0")" 2>/dev/null && pwd); [ -f "$KIT/kit.sh" ] || KIT=/data/local/tmp/stepx-kit
G="$KIT/gms"; W="$KIT/work"; H="$KIT/hal"; L="$KIT/kit.log"
# 旧常量 PATCHED_MD5=7b4065ce… 已废弃（整文件 md5 不再作为判定，见 hal_patch 注释）
NS=/data/adb/ksu/bin/busybox
log(){ echo "$(date '+%F %T') $*" >> "$L" 2>/dev/null; echo "$*"; }
die(){ log "RESULT=FAIL $*"; exit 1; }
need_root(){ [ "$(id -u)" = 0 ] || die need_root; }

# ---------- HAL 补丁 ----------
# 权威判定 = 3 个补丁点的字节（原始 01040054/e80f40b9/20050034，补丁后 1f2003d5/28008052/29000014）。
# 不要用整文件 md5 判定：OTA 会重编译 vendor 库（md5 变化但补丁点字节不变）。实测教训：
# ① 12-17 升级后靠旧缓存（旧库生成的 patched lib）才通过——旧快照盖新库，同一类错误；
# ② 若缓存缺席，旧逻辑会在"补丁后 md5 不等于 PATCHED_MD5"处误拒合法补丁。
# 缓存必须记录生成时的源库 md5（.source_md5），源库变化即重新生成。
hex4(){ dd if="$1" bs=1 skip=$2 count=4 2>/dev/null | od -An -tx1 | tr -d ' \n'; }
file_patched(){ local f=$1
  [ "$(hex4 "$f" 0x326e0)" = "1f2003d5" ] && [ "$(hex4 "$f" 0x326e4)" = "28008052" ] && [ "$(hex4 "$f" 0x32714)" = "29000014" ]
}
hal_patched_now(){ file_patched /vendor/lib64/libar-gsl.so; }
hal_patch(){
  need_root
  local SRC=/vendor/lib64/libar-gsl.so DST=$H/libar-gsl-patched.so
  local m0; m0=$(md5sum "$SRC" | cut -d' ' -f1)
  if [ -f "$DST" ] && [ -f "$H/.source_md5" ] && [ "$(cat "$H/.source_md5" 2>/dev/null)" = "$m0" ] && file_patched "$DST"; then
    log "hal_patch=ok cached (src_md5=$m0)"; return 0
  fi
  mkdir -p "$H"; cp -f "$SRC" "$DST" || die "cannot read $SRC"
  # 校验原始指令（file offset == VMA，r-x 段 off 0x14000 = vaddr 0x14000）
  [ "$(hex4 "$DST" 0x326e0)" = "01040054" ] || { rm -f "$DST"; die "libar-gsl bytes @0x326e0 differ (OTA changed code layout? do not patch)"; }
  [ "$(hex4 "$DST" 0x326e4)" = "e80f40b9" ] || { rm -f "$DST"; die "libar-gsl bytes @0x326e4 differ (OTA changed code layout? do not patch)"; }
  [ "$(hex4 "$DST" 0x32714)" = "20050034" ] || { rm -f "$DST"; die "libar-gsl bytes @0x32714 differ (OTA changed code layout? do not patch)"; }
  printf '\x1f\x20\x03\xd5' | dd of="$DST" bs=1 seek=$((0x326e0)) conv=notrunc 2>/dev/null   # b.ne -> nop
  printf '\x28\x00\x80\x52' | dd of="$DST" bs=1 seek=$((0x326e4)) conv=notrunc 2>/dev/null   # ldr w8,[sp,#0xc] -> mov w8,#1
  printf '\x29\x00\x00\x14' | dd of="$DST" bs=1 seek=$((0x32714)) conv=notrunc 2>/dev/null   # cbz w0 -> b 0x327b8
  # 补丁后按补丁点字节验证（不看整文件 md5）
  file_patched "$DST" || { rm -f "$DST"; die "patch verify failed"; }
  printf '%s\n' "$m0" > "$H/.source_md5"; chown 0:0 "$H/.source_md5"
  chown 0:0 "$DST"; chmod 644 "$DST"; chcon u:object_r:vendor_file:s0 "$DST" 2>/dev/null
  log "hal_patch=ok src_md5=$m0"
}
hal_bind(){
  need_root; [ -f "$H/libar-gsl-patched.so" ] || hal_patch
  if hal_patched_now; then log "hal_bind=already"; return 0; fi
  mount --bind "$H/libar-gsl-patched.so" /vendor/lib64/libar-gsl.so || die "hal_bind mount failed"
  hal_patched_now || die "hal_bind verify failed"
  log "hal_bind=ok"
}

# ---------- GMS 挂载（整目录 bind） ----------
TARGETS="/product/priv-app /product/etc/permissions /product/etc/sysconfig /product/etc/default-permissions /system_ext/priv-app /system_ext/etc/permissions"
gms_umount(){
  need_root
  for d in $TARGETS; do mountpoint -q "$d" 2>/dev/null && umount -l "$d" 2>/dev/null && log "umount $d"; done
}
copy_orig(){ [ -d "$W/$2" ] && [ "$(ls "$W/$2" 2>/dev/null | wc -l)" -ge 1 ] && return 0; mkdir -p "$W"; if [ -d "$1" ]; then log "copy $1"; cp -a "$1" "$W/$2" || die "copy $1"; else mkdir -p "$W/$2"; fi; }
sync_work_version(){
  local CUR_FP; CUR_FP=$(getprop ro.build.fingerprint)
  local OLD_FP=""; [ -f "$W/.build_fingerprint" ] && OLD_FP=$(cat "$W/.build_fingerprint" 2>/dev/null)
  if [ -d "$W" ] && [ "$OLD_FP" != "$CUR_FP" ]; then
    log "work_stale old_fp=${OLD_FP:-missing} new_fp=$CUR_FP; rebuilding $W"
    rm -rf "$W" || die "rm stale $W"
  fi
}
gms_mount(){
  need_root
  [ -f "$G/product/priv-app/GmsCore/GmsCore.apk" ] && [ -f "$G/product/priv-app/Phonesky/Phonesky.apk" ] && [ -f "$G/system_ext/priv-app/GoogleServicesFramework/GoogleServicesFramework.apk" ] || die "gms pkg missing (put MindTheGapps trio under $KIT/gms)"
  local CUR_FP; CUR_FP=$(getprop ro.build.fingerprint)
  local OLD_FP=""; [ -f "$W/.build_fingerprint" ] && OLD_FP=$(cat "$W/.build_fingerprint" 2>/dev/null)
  if mountpoint -q /product/priv-app; then
    if [ "$OLD_FP" = "$CUR_FP" ]; then
      log "gms_mount=already"; GMS_MOUNT_FRESH=0; return 0
    fi
    log "gms_mount=stale_mounted old_fp=${OLD_FP:-missing} new_fp=$CUR_FP; remounting"
  fi
  GMS_MOUNT_FRESH=1
  gms_umount
  sync_work_version
  copy_orig /product/priv-app              product_privapp
  copy_orig /system_ext/priv-app           systemext_privapp
  copy_orig /product/etc/permissions       product_perms
  copy_orig /system_ext/etc/permissions    systemext_perms
  copy_orig /product/etc/sysconfig         product_sysconfig
  copy_orig /product/etc/default-permissions product_defaultperms
  printf '%s\n' "$CUR_FP" > "$W/.build_fingerprint" || die "write .build_fingerprint"
  mkdir -p "$W/product_privapp/GmsCore" "$W/product_privapp/Phonesky" "$W/systemext_privapp/GoogleServicesFramework" "$W/product_sysconfig" "$W/product_defaultperms"
  cp -f "$G/product/priv-app/GmsCore/GmsCore.apk" "$W/product_privapp/GmsCore/" || die "cp GmsCore"
  cp -f "$G/product/priv-app/Phonesky/Phonesky.apk" "$W/product_privapp/Phonesky/" || die "cp Phonesky"
  cp -f "$G/system_ext/priv-app/GoogleServicesFramework/GoogleServicesFramework.apk" "$W/systemext_privapp/GoogleServicesFramework/" || die "cp GSF"
  cp -f "$G/product/etc/permissions/"*.xml        "$W/product_perms/"
  cp -f "$G/system_ext/etc/permissions/"*.xml     "$W/systemext_perms/"
  cp -f "$G/product/etc/sysconfig/"*.xml           "$W/product_sysconfig/" 2>/dev/null || die "sysconfig xml missing (required for FGS systemExempted exemption)"
  cp -f "$G/product/etc/default-permissions/"*.xml "$W/product_defaultperms/" 2>/dev/null
  find "$W" -type d -exec chmod 755 {} \; ; find "$W" -type f -exec chmod 644 {} \; ; chown -R 0:0 "$W"
  chcon -R u:object_r:system_file:s0 "$W" 2>/dev/null
  mount --bind "$W/product_privapp"      /product/priv-app            || die "bind priv-app"
  mount --bind "$W/product_perms"        /product/etc/permissions     || die "bind product perms"
  mount --bind "$W/product_sysconfig"    /product/etc/sysconfig       || die "bind sysconfig"
  mount --bind "$W/product_defaultperms" /product/etc/default-permissions || die "bind default-permissions"
  mount --bind "$W/systemext_privapp"    /system_ext/priv-app         || die "bind system_ext priv-app"
  mount --bind "$W/systemext_perms"      /system_ext/etc/permissions  || die "bind system_ext perms"
  touch "$W/.done"; log "gms_mount=ok"
  # 三件套可能被系统/之前的实验置为 disabled（enabled=2），PMS 重扫后沿用该状态 → 启动器看不到 Play 商店。
  # 重启前先尝试一次（脚本若在 kill system_server 之后被掐断也不至于丢状态）。
  # 但此时 PMS 还不认识这几个包，pm enable 可能长时间阻塞（实测把整个流程卡死）→ 必须限时。
  for p in com.android.vending com.google.android.gms com.google.android.gsf; do timeout 8 pm enable $p >/dev/null 2>&1 || true; done
}

# ---------- framework ----------
# 等 PMS 真正就绪：boot_completed + bootanim stopped + 能解析到相机 Activity
# （kill system_server 后 PMS 重建包状态需要时间，过早操作会留下 stopped=true 的坏状态）
wait_pms_ready(){
  local n=0
  while [ $n -lt 90 ]; do
    [ "$(getprop sys.boot_completed)" = 1 ] && [ "$(getprop init.svc.bootanim)" = stopped ] && break
    sleep 2; n=$((n+1))
  done
  # 再等包解析可用（最多 60s）
  n=0
  while [ $n -lt 30 ]; do
    if cmd package resolve-activity -a android.media.action.STILL_IMAGE_CAMERA 2>/dev/null | grep -q 'name='; then
      log "pms_ready after ${n}x2s"; return 0
    fi
    sleep 2; n=$((n+1))
  done
  log "WARN pms_ready timeout (camera activity unresolved)"
  return 1
}

# 相机预热：让 cameraserver 的 QMI 会话提前建立，避免用户首次打开时 HAL abort
# 用 BACK 退出而不是 force-stop —— force-stop 会写 stopped=true，导致 Activity 无法解析
warmup_camera(){
  local n=0
  while [ $n -lt 10 ]; do
    if am start -W -a android.media.action.STILL_IMAGE_CAMERA >/dev/null 2>&1; then
      sleep 4
      input keyevent KEYCODE_BACK >/dev/null 2>&1
      sleep 2
      log "camera_warmup=ok"
      return 0
    fi
    sleep 2; n=$((n+1))
  done
  log "WARN camera_warmup failed (non-fatal)"
  return 0
}

# 同一次开机只允许重启 framework 一次。Termux:Boot / StepX Kit 在 framework 重启后会再次收到 BOOT_COMPLETED，
# 若再 kill 一次 system_server，5 分钟内累计多次就会触发 Rescue Party（弹"恢复出厂/再试一次"）。
# 用 /data 下的标记文件（按 boot_id）做原子锁，任何调用方重复触发都直接跳过。
restart_framework(){
  need_root
  hal_patched_now || die "hal not patched (would bootloop); run: sh kit.sh hal-bind"
  local BID; BID=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null)
  local LOCK=/data/local/tmp/stepx-kit/.restarted-$BID
  if [ -f "$LOCK" ]; then log "restart_framework=skip (already restarted this boot; Rescue Party guard)"; return 0; fi
  # 直接调用 restart-framework 子命令时没有经过 gms_mount，GMS_MOUNT_FRESH 为空 → 视为允许（保留子命令语义）
  if [ "${GMS_MOUNT_FRESH:-1}" = 0 ] && mountpoint -q /product/priv-app; then
    log "restart_framework=skip (GMS was already mounted before this call; PMS already scanned it)"; return 0
  fi
  n=0; while [ "$(getprop sys.boot_completed)" != 1 ] && [ $n -lt 60 ]; do sleep 2; n=$((n+1)); done; sleep 5
  touch "$LOCK"; ls -t /data/local/tmp/stepx-kit/.restarted-* 2>/dev/null | tail -n +4 | xargs rm -f 2>/dev/null
  log "restart_framework=start old=$(pidof system_server)"
  logcat -c -b crash 2>/dev/null
  # 重启前 PMS 还不认识新挂的包，pm enable 可能长时间阻塞 → 限时，真正生效靠重启后的那一轮
  for p in com.android.vending com.google.android.gms com.google.android.gsf; do timeout 8 pm enable $p >/dev/null 2>&1 || true; done
  local OLD; OLD=$(pidof system_server); kill "$OLD" || die "kill system_server"
  n=0; while [ $n -lt 60 ]; do sleep 3; n=$((n+1)); local NEW; NEW=$(pidof system_server 2>/dev/null); [ -n "$NEW" ] && [ "$NEW" != "$OLD" ] && [ "$(getprop init.svc.bootanim)" = stopped ] && break; done
  sleep 8; local NEW; NEW=$(pidof system_server); [ -n "$NEW" ] && [ "$NEW" != "$OLD" ] || die "system_server did not come back"
  local F; F=$(logcat -d -b crash 2>/dev/null | grep -A2 'FATAL EXCEPTION IN SYSTEM PROCESS' | grep -vE '^[[:space:]]+at ' | head -3 | tr '\n' ' ')
  [ -z "$F" ] || die "fatal after restart: $F"
  for p in com.android.vending com.google.android.gms com.google.android.gsf; do timeout 8 pm enable $p >/dev/null 2>&1 || true; done
  # 等 PMS 重建完包状态，再预热相机（消耗掉 HAL 的第一次 QMI 握手）
  wait_pms_ready
  grant_runtime_perms
  warmup_camera
  log "restart_framework=ok old=$OLD new=$NEW"
}

# MindTheGapps 的 default-permissions 只在 PMS 首次扫描时应用；GMS/Play 一旦以 /data/app 的 UPDATED_SYSTEM_APP
# 形态存在就不会被重新应用，导致 GET_ACCOUNTS / READ_PHONE_STATE / POST_NOTIFICATIONS 等运行时权限全部缺失
# （GMS 读不到自己的账号、checkin 缺硬件信息、Play 判设备未认证）。按"已声明的运行时权限"逐个补授，幂等。
grant_runtime_perms(){
  need_root
  local pkgs="com.google.android.gms com.android.vending com.google.android.gsf" n f pkg perm
  for pkg in $pkgs; do
    n=0; f=0
    for perm in $(dumpsys package $pkg 2>/dev/null | sed -n '/requested permissions:/,/install permissions:/p' | grep -oE '(android|com\.google\.android[a-z\.]*)\.permission\.[A-Z_]+'); do
      if pm grant "$pkg" "$perm" >/dev/null 2>&1; then n=$((n+1)); else f=$((f+1)); fi
    done
    log "grant_runtime_perms $pkg granted=$n skipped=$f"
  done
}

# StepOSFreeze 豁免：/data/system/freeze/freeze_config.json（version 须 >= /system_ext 默认，否则被忽略）。
# 微服务型应用（microG / Termux / Termux:Boot / 代理）被冻结后 provider 调用超时，表现为 ReVanced 掉音轨、
# 自启链路卡死、checkin 发不出去。做法：复制系统默认配置 → 追加 skip_freeze_list → 抬 version 写回。
# 立即生效用 dumpsys activity freeze whiteAdd；持久生效靠这个文件。幂等：对已存在的配置就地补写
# 缺失的包名（不整体覆盖，手动加过的条目保留）——否则老版本脚本生成的配置永远缺新包名
# （实测教训：skip_freeze_list 只有 com.termux，com.termux.boot 开机即被 StepOSFreeze 冻结，自启链卡死）。
freeze_exempt(){
  need_root
  local D=/data/system/freeze
  local F=$D/freeze_config.json
  local S=/system_ext/etc/freeze/freeze_config.json
  local pkgs="com.termux com.termux.boot app.revanced.android.gms app.revanced.android.youtube com.follow.clash"
  for p in $pkgs; do dumpsys activity freeze whiteAdd $p >/dev/null 2>&1; done
  # 无持久配置时从系统默认复制生成；有就直接进入补写分支
  if [ ! -f "$F" ]; then
    [ -f "$S" ] || { log "freeze_exempt=skip (no system default at $S; runtime whiteAdd applied)"; return 0; }
    mkdir -p "$D"; cp -f "$S" "$F.tmp"
  else
    cp -f "$F" "$F.tmp"
  fi
  if command -v python3 >/dev/null 2>&1 || [ -x /data/adb/ksu/bin/busybox ]; then
    # 没有 python 就用 sed 做：在 skip_freeze_list 的最后一个元素后追加
    # 收集缺失包名（换行分隔），交给 awk 统一处理：单行数组 / 多行数组 / 空数组三种形态。
    # 教训：① 配置是多行 JSON，sed 的 \[.*\] 是行匹配，永远插不进去；② adb 传输会带 \r，
    # 让"行尾是 ["的判断失效误走 sed 分支；③ ${ins%\n} 在 mksh 里只删字面 n。故先 tr -d '\r'。
    tr -d '\r' < "$F.tmp" > "$F.tmp2" && mv -f "$F.tmp2" "$F.tmp"
    local missing="" p
    for p in $pkgs; do grep -q "\"$p\"" "$F.tmp" || missing="$missing$p
"; done
    if [ -n "$missing" ]; then
      MISSING="$missing" awk '
        BEGIN { n = split(ENVIRON["MISSING"], e, "\n") }
        { L[NR] = $0 }
        END {
          for (i = 1; i <= NR; i++) {
            line = L[i]
            if (line !~ /"skip_freeze_list"/) { print line; continue }
            m = 0; for (j = 1; j <= n; j++) if (e[j] != "") a[++m] = e[j]
            if (m == 0) { print line; continue }
            if (line ~ /\][ \t]*$/) {          # 单行数组 "skip_freeze_list": [ ... ]
              add = ""
              for (j = 1; j <= m; j++) add = add " \"" a[j] "\","
              sub(/\]/, add " ]", line); print line
            } else {                            # 多行数组
              print line
              k = i + 1; while (k <= NR && L[k] ~ /^[ \t]*$/) k++
              empty = (k <= NR && L[k] ~ /^[ \t]*\]/)
              for (j = 1; j <= m; j++) print "    \"" a[j] "\"" ((j < m || !empty) ? "," : "")
            }
          }
        }' "$F.tmp" > "$F.tmp2" && mv -f "$F.tmp2" "$F.tmp"
    fi
    mv -f "$F.tmp" "$F"; chown system:system "$F"; chmod 644 "$F"; restorecon "$F" 2>/dev/null
    log "freeze_exempt=ok (skip list written; takes effect on next boot, runtime whiteAdd applied now)"
  else
    log "freeze_exempt=skip (no tool to edit json; runtime whiteAdd applied)"
  fi
}

# ---------- adb 回环加固 ----------
# 前提（一次性，需 root）：setprop persist.adb.tcp.port 5555 → 每次开机 adbd 监听 [::]:5555，StepX Kit 用本机 adb 回环
# 以 shell 身份点火（不需要 Shizuku/电脑）。实测本机的 adb 密钥会被自动接受，等于局域网无门槛，所以拿到 root 后
# 把监听改成仅 IPv6 回环。service.adb.listen_addrs 不是 persist 属性，每次开机由本命令（StepX Kit 自动）重设。
adb_hardening(){
  need_root
  local P; P=$(getprop persist.adb.tcp.port)
  [ -n "$P" ] || { log "adb_hardening=skip (persist.adb.tcp.port 未设置)"; return 0; }
  setprop service.adb.listen_addrs "tcp:[::1]:$P" || die "setprop listen_addrs failed"
  # 重启 adbd 会掐断当前这条 adb 会话（USB 或回环）：延迟 2s、脱离会话组（setsid）在后台做，
  # 让调用方先把输出收完，也避免 adbd 回收子进程组时把它一起杀掉
  nohup setsid sh -c 'sleep 2; setprop ctl.restart adbd' >/dev/null 2>&1 &
  log "adb_hardening=ok (adbd -> [::1]:$P, restart in 2s)"
}

# ---------- 状态 ----------
status(){
  echo "kit_dir=$KIT"
  echo "uid=$(id -u)"
  if hal_patched_now; then echo "hal=patched"; else echo "hal=stock"; fi
  local CUR_FP; CUR_FP=$(getprop ro.build.fingerprint)
  local OLD_FP=""; [ -f "$W/.build_fingerprint" ] && OLD_FP=$(cat "$W/.build_fingerprint" 2>/dev/null)
  [ "$OLD_FP" = "$CUR_FP" ] && echo "work_fp_match=yes" || echo "work_fp_match=no"
  for d in $TARGETS; do if mountpoint -q "$d" 2>/dev/null; then echo "mount_${d#/}=yes"; else echo "mount_${d#/}=no"; fi; done | tr '/' '_'
  for p in com.google.android.gsf com.google.android.gms com.android.vending; do echo "pkg_$p=$(pm path $p 2>/dev/null | head -1)"; done
  echo "ss_pid=$(pidof system_server 2>/dev/null) hal_pid=$(pidof audiohalservice.qti 2>/dev/null) boot_completed=$(getprop sys.boot_completed)"
  echo "gms_procs=$(ps -A -o NAME 2>/dev/null | grep -cE 'com.google.android.(gms|gsf)|vending')"
  echo "fatal_count=$(logcat -d -b crash 2>/dev/null | grep -c 'FATAL EXCEPTION IN SYSTEM PROCESS')"
  echo "gms_perms_granted=$(dumpsys package com.google.android.gms 2>/dev/null | grep -c 'granted=true')"
  BID=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null); [ -f "$KIT/.restarted-$BID" ] && echo "restarted_this_boot=yes" || echo "restarted_this_boot=no"
  local U; U=$(dumpsys package com.google.android.gms 2>/dev/null | grep -m1 -oE 'userId=[0-9]+' | cut -d= -f2)
  if [ -n "$U" ] && [ "$(id -u)" = 0 ]; then if su "$U" -c 'toybox nc -z -w 6 play.googleapis.com 443' >/dev/null 2>&1; then echo "dns_as_gms=ok"; else echo "dns_as_gms=FAIL"; fi; fi
  log "status done"
}

# ---------- 入口 ----------
case "${1:-status}" in
  status) status ;;
  hal-patch) hal_patch && log "RESULT=OK hal_patch" ;;
  hal-bind) hal_bind && log "RESULT=OK hal_bind" ;;
  gms-mount) gms_mount && log "RESULT=OK gms_mount" ;;
  gms-umount) gms_umount && log "RESULT=OK gms_umount" ;;
  restart-framework) restart_framework && log "RESULT=OK restart_framework" ;;
  warmup) warmup_camera && log "RESULT=OK warmup" ;;
  grant-perms) grant_runtime_perms && log "RESULT=OK grant_perms" ;;
  freeze-exempt) freeze_exempt && log "RESULT=OK freeze_exempt" ;;
  # gms / all：本次开机已挂载时 gms_mount 返回 already；restart_framework 由 boot 锁把守，
  # 第二次调用直接 skip。所以 Termux:Boot 在 framework 重启后重播 BOOT_COMPLETED 时，整条链是安全的 no-op：
  # 不再 kill system_server（否则 5 分钟内累计多次 → Rescue Party → "恢复出厂 / 再试一次"）。
  gms|all)
    hal_patch && hal_bind && gms_mount || exit 1
    restart_framework || exit 1
    grant_runtime_perms; freeze_exempt; adb_hardening
    log "RESULT=OK gms" ;;
  uninstall) gms_umount; rm -rf /data/local/tmp/stepx-kit; log "RESULT=OK uninstall" ;;
  adb-hardening) adb_hardening && log "RESULT=OK adb_hardening" ;;
  *) echo "usage: sh kit.sh {status|hal-patch|hal-bind|gms-mount|gms-umount|restart-framework|warmup|grant-perms|freeze-exempt|gms|all|uninstall|adb-hardening}"; exit 2 ;;
esac
