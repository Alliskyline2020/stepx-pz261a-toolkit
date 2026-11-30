#!/system/bin/sh
# Read-only: OpenClaw environment status (run as root).
echo "== id =="; id
echo "== persist.openclaw.* props =="
getprop | grep -E '^\[(persist|sys)\.openclaw' | sort
echo "== service state =="
getprop init.svc.openclaw_env; getprop init.svc.openclaw_install
echo "== rootfs mount =="
mount | grep -i openclaw | head -5
ls -ldZ /mnt/openclaw/rootfs 2>&1 | head -2
ls -laZ /mnt/openclaw/rootfs/usr/local/bin/ 2>&1 | head -12
echo "== sudo daemon / gateway sockets =="
cat /proc/net/tcp | awk 'NR>1 && $4=="0A" {split($2,a,":"); printf "  port %d uid %s\n", strtonum("0x" a[2]), $8}' | sort -u | grep -E '  (8900|18789|18790|18791|18800) '
echo "== stepclaw app =="
pm path com.stepos.stepclaw 2>&1 | head -1
dumpsys package com.stepos.stepclaw 2>/dev/null | grep -E 'versionName|enabled=' | head -3
echo "== who starts openclaw_env at boot (logcat) =="
logcat -d -b all 2>/dev/null | grep -iE 'openclaw_env|sys\.openclaw' | head -8
echo "== SELinux: can zygote domain touch uhid? (policy check via sesearch not available; sample contexts) =="
ls -laZ /dev/uhid
getenforce
