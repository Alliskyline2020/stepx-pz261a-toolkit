#!/system/bin/sh
echo "== labels of installed system apks =="
ls -laZ /product/priv-app/Phonesky/ /product/priv-app/GmsCore/ /system_ext/priv-app/GoogleServicesFramework/ 2>&1 | head -12
echo "== PM scan logs for our packages =="
logcat -d -b system -v brief 2>/dev/null | grep -iE 'PackageManager.*(gms|vending|gsf|GoogleServices)|PackageScan|Failed to parse|INSTALL_PARSE' | tail -25
echo "== vending dump head =="
dumpsys package com.android.vending 2>/dev/null | head -40
echo "== activity/service counts =="
for p in com.android.vending com.google.android.gms com.google.android.gsf; do echo "-- $p"; dumpsys package $p 2>/dev/null | grep -cE '^\s+[0-9a-f]+ com\.'; pm dump $p 2>/dev/null | grep -cE 'Activity Resolver Table|Service Resolver'; done
echo "== try install-existing =="
pm install-existing --user 0 com.android.vending 2>&1 | tail -3
pm install-existing --user 0 com.google.android.gms 2>&1 | tail -3
pm install-existing --user 0 com.google.android.gsf 2>&1 | tail -3
