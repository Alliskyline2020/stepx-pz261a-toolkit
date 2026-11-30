#!/system/bin/sh
# Diagnose: mount namespaces (su vs global), overlay presence, package state of gapps.
echo "== shell view: mountinfo for /product & /system_ext =="
grep -E ' /product | /system_ext ' /proc/self/mountinfo | head -4
echo "== su view =="
su -c 'grep -E " /product | /system_ext " /proc/self/mountinfo | head -4'
echo "== su mount namespace id vs shell =="
su -c 'readlink /proc/self/ns/mnt'; readlink /proc/self/ns/mnt; readlink /proc/1/ns/mnt
echo "== ls /product/priv-app (shell view) =="
ls /product/priv-app | head -20
echo "== package state =="
pm list packages -f 2>/dev/null | grep -E 'com.google.android.gms|com.android.vending|com.google.android.gsf'
dumpsys package com.android.vending 2>/dev/null | grep -E 'User 0:|enabled=|stopped=|codePath=' | head -5
echo "== resolve Play Store activity =="
cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.LAUNCHER com.android.vending 2>&1 | tail -3
echo "== gms activity =="
cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.LAUNCHER com.google.android.gms 2>&1 | tail -3
