#!/system/bin/sh
# Uninstall GBox + its overlay; list leftovers; check whether GMS APKs exist anywhere on /sdcard
echo "== before =="
pm list packages | grep -iE 'gbox|gms\.android|google' || true
echo "== uninstall =="
for p in com.gbox.android com.gms.android.ncm.overlay.common; do
  echo "-- $p"
  pm uninstall --user 0 $p 2>&1 || pm uninstall $p 2>&1
done
echo "== after =="
pm list packages | grep -iE 'gbox|gms\.android|google' || echo "  (no gbox/google packages left)"
echo "== leftover dirs =="
ls -d /data/user/0/com.gbox* /data/user_de/0/com.gbox* /sdcard/Android/data/com.gbox* 2>/dev/null || echo "  none visible"
echo "== existing gapps apks on device =="
find /sdcard -maxdepth 3 -iname '*.apk' 2>/dev/null | head -20
