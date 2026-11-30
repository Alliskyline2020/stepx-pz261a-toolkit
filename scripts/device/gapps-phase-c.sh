#!/system/bin/sh
# Phase C: verify GMS installed as system priv-app and running.
echo "== boot state =="; getprop sys.boot_completed; uptime
echo "== mounts still in place =="; mount | grep -E ' on (/product|/system_ext) ' | head -2
echo "== package paths =="
for p in com.google.android.gsf com.google.android.gms com.android.vending; do printf '  %-28s ' "$p"; pm path $p 2>/dev/null | head -2 | tr '\n' ' '; echo; done
echo "== privileged flags / key permissions =="
dumpsys package com.google.android.gms 2>/dev/null | grep -E 'versionName|codePath=|flags=|PRIVILEGED|MANAGE_USERS' | head -8
echo "== processes =="
ps -A -o PID,USER,NAME 2>/dev/null | grep -E 'gms|vending|gsf' | head -8
echo "== crash buffer =="
logcat -d -b crash -v brief 2>/dev/null | grep -E 'Process:|FATAL EXCEPTION|SecurityException' | tail -8
echo "== account authenticator =="
dumpsys account 2>/dev/null | grep -i 'type=com.google' | head -3
echo "== launch Play Store =="
am start -W -n com.android.vending/com.google.android.finsky.activities.MainActivity 2>&1 | head -6
sleep 5
dumpsys window 2>/dev/null | grep -E 'mCurrentFocus' | head -2
