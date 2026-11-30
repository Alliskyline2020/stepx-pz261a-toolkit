#!/system/bin/sh
# Phase B: schedule framework restart (detached) so PackageManager rescans /product /system_ext overlays.
nohup sh -c 'sleep 2; stop; sleep 4; start; echo restart-done >> /data/local/tmp/fw-restart.log' >/data/local/tmp/fw-restart.log 2>&1 &
echo "framework restart scheduled (overlays are RAM-only; a full reboot would undo everything)"
mount | grep -E ' on (/product|/system_ext) ' | head -2
