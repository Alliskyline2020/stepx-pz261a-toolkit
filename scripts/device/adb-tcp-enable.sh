#!/system/bin/sh
# adb-tcp-enable.sh —— 第一步验证：让 adbd 持久监听 tcp:5555（本机 adb 回环用）
#   用法: adb shell su -c 'sh /data/local/tmp/adb-tcp-enable.sh'
#   可逆: setprop persist.adb.tcp.port "" ; setprop ctl.restart adbd
L=/data/local/tmp/adb-tcp-enable.log
log(){ echo "$(date '+%F %T') $*" | tee -a "$L"; }
[ "$(id -u)" = 0 ] || { log "RESULT=FAIL need_root"; exit 1; }
log "before: service.adb.tcp.port='$(getprop service.adb.tcp.port)' persist.adb.tcp.port='$(getprop persist.adb.tcp.port)' adbd_pid=$(getprop init.svc_debug_pid.adbd) usb=$(getprop sys.usb.config)"
if setprop persist.adb.tcp.port 5555; then log "setprop persist.adb.tcp.port=5555 ok"; else log "RESULT=FAIL setprop (rc=$?)"; dmesg 2>/dev/null | grep -i avc | tail -n 3 | tee -a "$L"; exit 2; fi
log "after: persist.adb.tcp.port='$(getprop persist.adb.tcp.port)'"
# 把重启 adbd 放到独立进程里：adbd 一死，当前这个 shell 也会跟着没
(nohup sh -c 'sleep 1; setprop ctl.restart adbd' >/dev/null 2>&1 &)
log "adbd restart scheduled (1s)"
