#!/system/bin/sh
echo "== system_server / zygote =="
ps -A -o PID,PPID,NAME 2>/dev/null | grep -E 'system_server|zygote' 
echo "== services =="
getprop init.svc.zygote; getprop init.svc.system_server 2>/dev/null; getprop sys.boot_completed
echo "== system_server crash/tombstones =="
ls -lt /data/tombstones 2>/dev/null | head -5
logcat -d -b crash -v brief 2>/dev/null | grep -iE 'system_server|Watchdog|Fatal signal|FATAL EXCEPTION' | tail -10
echo "== recent system_server logs =="
logcat -d -b system -b main -v brief 2>/dev/null | grep -iE 'system_server|SystemServer|Watchdog|FATAL|Zygote.*died|crash' | tail -20
echo "== uptime / boot id =="
uptime; cat /proc/sys/kernel/random/boot_id
