#!/system/bin/sh
# stepx-kit —— StepX PZ261A 临时 root 之后的 GMS 一体化脚本（在手机上以 root 运行）
#
#   sh kit.sh status             查看 root / HAL 补丁 / GMS 挂载 / 包 / 进程 / DNS 状态
#   sh kit.sh hal-patch          用本机 /vendor/lib64/libar-gsl.so 现场生成 HAL 补丁库（逐字节校验）
#   sh kit.sh hal-bind           把补丁库 bind 到 /vendor/lib64/libar-gsl.so（内存，重启还原）
#   sh kit.sh gms-mount          MindTheGapps 三件套 + sysconfig 整目录 bind mount
#   sh kit.sh gms-umount         卸掉上面这些 bind
#   sh kit.sh restart-framework  kill system_server 让 PMS 重扫（需要 HAL 补丁，否则必死循环）
#   sh kit.sh gms                hal-bind + gms-mount + restart-framework + 启用三件套
#   sh kit.sh all                hal-patch + gms
#   sh kit.sh uninstall          gms-umount + 删除 /data/local/tmp/stepx-kit
#
# 设计约束：
#   * 只做 bind mount（内存），不写任何分区；重启后全部还原
#   * HAL 补丁前校验原始字节，补丁后校验 md5，OTA 换库则拒绝
#   * 幂等：重复执行安全；所有输出 KEY=VALUE 便于 APK 解析
set -u
KIT=$(cd "$(dirname "$0")" 2>/dev/null && pwd); [ -f "$KIT/kit.sh" ] || KIT=/data/local/tmp/stepx-kit
G="$KIT/gms"; W="$KIT/work"; H="$KIT/hal"; L="$KIT/kit.log"
PATCHED_MD5=7b4065ce154f92fda97cb4464edf69a3
NS=/data/adb/ksu/bin/busybox
log(){ echo "$(date '+%F %T') $*" >> "$L" 2>/dev/null; echo "$*"; }
die(){ log "RESULT=FAIL $*"; exit 1; }
need_root(){ [ "$(id -u)" = 0 ] || die need_root; }

# ---------- HAL 补丁 ----------
hal_patched_now(){ md5sum /vendor/lib64/libar-gsl.so 2>/dev/null | grep -q "$PATCHED_MD5"; }
hex4(){ dd if="$1" bs=1 skip=$2 count=4 2>/dev/null | od -An -tx1 | tr -d ' \n'; }
hal_patch(){
  need_root
  local SRC=/vendor/lib64/libar-gsl.so DST=$H/libar-gsl-patched.so
  if [ -f "$DST" ] && [ "$(md5sum "$DST" | cut -d' ' -f1)" = "$PATCHED_MD5" ]; then log "hal_patch=ok cached"; return 0; fi
  mkdir -p "$H"; cp -f "$SRC" "$DST" || die "cannot read $SRC"
  local m0; m0=$(md5sum "$DST" | cut -d' ' -f1)
  if [ "$m0" = "$PATCHED_MD5" ]; then log "hal_patch=ok (stock path already carries patched lib)"; chown 0:0 "$DST"; chmod 644 "$DST"; chcon u:object_r:vendor_file:s0 "$DST" 2>/dev/null; return 0; fi
  # 校验原始指令（file offset == VMA，r-x 段 off 0x14000 = vaddr 0x14000）
  [ "$(hex4 "$DST" 0x326e0)" = "01040054" ] || { rm -f "$DST"; die "libar-gsl bytes @0x326e0 differ (OTA? do not patch)"; }
  [ "$(hex4 "$DST" 0x326e4)" = "e80f40b9" ] || { rm -f "$DST"; die "libar-gsl bytes @0x326e4 differ (OTA? do not patch)"; }
  [ "$(hex4 "$DST" 0x32714)" = "20050034" ] || { rm -f "$DST"; die "libar-gsl bytes @0x32714 differ (OTA? do not patch)"; }
  printf '\x1f\x20\x03\xd5' | dd of="$DST" bs=1 seek=$((0x326e0)) conv=notrunc 2>/dev/null   # b.ne -> nop
  printf '\x28\x00\x80\x52' | dd of="$DST" bs=1 seek=$((0x326e4)) conv=notrunc 2>/dev/null   # ldr w8,[sp,#0xc] -> mov w8,#1
  printf '\x29\x00\x00\x14' | dd of="$DST" bs=1 seek=$((0x32714)) conv=notrunc 2>/dev/null   # cbz w0 -> b 0x327b8
  local m; m=$(md5sum "$DST" | cut -d' ' -f1)
  [ "$m" = "$PATCHED_MD5" ] || { log "WARN patched md5=$m (expected $PATCHED_MD5): libar-gsl version differs, refusing"; rm -f "$DST"; die "md5 mismatch after patch"; }
  chown 0:0 "$DST"; chmod 644 "$DST"; chcon u:object_r:vendor_file:s0 "$DST" 2>/dev/null
  log "hal_patch=ok md5=$m"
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
gms_mount(){
  need_root
  [ -f "$G/product/priv-app/GmsCore/GmsCore.apk" ] && [ -f "$G/product/priv-app/Phonesky/Phonesky.apk" ] && [ -f "$G/system_ext/priv-app/GoogleServicesFramework/GoogleServicesFramework.apk" ] || die "gms pkg missing (put MindTheGapps trio under $KIT/gms)"
  if mountpoint -q /product/priv-app && [ -f "$W/.done" ]; then log "gms_mount=already"; return 0; fi
  gms_umount
  copy_orig /product/priv-app              product_privapp
  copy_orig /system_ext/priv-app           systemext_privapp
  copy_orig /product/etc/permissions       product_perms
  copy_orig /system_ext/etc/permissions    systemext_perms
  copy_orig /product/etc/sysconfig         product_sysconfig
  copy_orig /product/etc/default-permissions product_defaultperms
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
}

# ---------- framework ----------
restart_framework(){
  need_root
  hal_patched_now || die "hal not patched (would bootloop); run: sh kit.sh hal-bind"
  n=0; while [ "$(getprop sys.boot_completed)" != 1 ] && [ $n -lt 60 ]; do sleep 2; n=$((n+1)); done; sleep 5
  logcat -c -b crash 2>/dev/null
  local OLD; OLD=$(pidof system_server); kill "$OLD" || die "kill system_server"
  n=0; while [ $n -lt 60 ]; do sleep 3; n=$((n+1)); local NEW; NEW=$(pidof system_server 2>/dev/null); [ -n "$NEW" ] && [ "$NEW" != "$OLD" ] && [ "$(getprop init.svc.bootanim)" = stopped ] && break; done
  sleep 8; local NEW; NEW=$(pidof system_server); [ -n "$NEW" ] && [ "$NEW" != "$OLD" ] || die "system_server did not come back"
  local F; F=$(logcat -d -b crash 2>/dev/null | grep -A2 'FATAL EXCEPTION IN SYSTEM PROCESS' | grep -vE '^[[:space:]]+at ' | head -3 | tr '\n' ' ')
  [ -z "$F" ] || die "fatal after restart: $F"
  for p in com.android.vending com.google.android.gms com.google.android.gsf; do pm enable $p >/dev/null 2>&1; done
  log "restart_framework=ok old=$OLD new=$NEW"
}

# ---------- 状态 ----------
status(){
  echo "kit_dir=$KIT"
  echo "uid=$(id -u)"
  if hal_patched_now; then echo "hal=patched"; else echo "hal=stock"; fi
  for d in $TARGETS; do if mountpoint -q "$d" 2>/dev/null; then echo "mount_${d#/}=yes"; else echo "mount_${d#/}=no"; fi; done | tr '/' '_'
  for p in com.google.android.gsf com.google.android.gms com.android.vending; do echo "pkg_$p=$(pm path $p 2>/dev/null | head -1)"; done
  echo "ss_pid=$(pidof system_server 2>/dev/null) hal_pid=$(pidof audiohalservice.qti 2>/dev/null) boot_completed=$(getprop sys.boot_completed)"
  echo "gms_procs=$(ps -A -o NAME 2>/dev/null | grep -cE 'com.google.android.(gms|gsf)|vending')"
  echo "fatal_count=$(logcat -d -b crash 2>/dev/null | grep -c 'FATAL EXCEPTION IN SYSTEM PROCESS')"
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
  gms) hal_bind && gms_mount && restart_framework && log "RESULT=OK gms" ;;
  all) hal_patch && hal_bind && gms_mount && restart_framework && log "RESULT=OK all" ;;
  uninstall) gms_umount; rm -rf /data/local/tmp/stepx-kit; log "RESULT=OK uninstall" ;;
  *) echo "usage: sh kit.sh {status|hal-patch|hal-bind|gms-mount|gms-umount|restart-framework|gms|all|uninstall}"; exit 2 ;;
esac
