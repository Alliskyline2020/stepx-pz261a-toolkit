#!/system/bin/sh
# Install real GMS trio as user apps, grant runtime perms, report state.
set -u
D=/data/local/tmp/gapps
echo "== install =="
for f in GoogleServicesFramework.apk GmsCore.apk Phonesky.apk; do
  echo "-- $f"
  pm install -r -g -d "$D/$f" 2>&1 | tail -3
done
echo "== packages =="
pm list packages | grep -E 'com.google.android.(gms|gsf)|com.android.vending' || echo "  none"
echo "== grant runtime permissions (best effort) =="
for p in com.google.android.gsf com.google.android.gms com.android.vending; do
  for perm in $(dumpsys package $p 2>/dev/null | sed -n 's/^ *\(android\.permission\.[A-Z_]*\): granted=.*/\1/p' | sort -u); do
    pm grant $p "$perm" 2>/dev/null && echo "  granted $p $perm"
  done
done
echo "== appops: allow background for gms/vending =="
cmd appops set com.google.android.gms RUN_IN_BACKGROUND allow 2>/dev/null
cmd appops set com.google.android.gms RUN_ANY_IN_BACKGROUND allow 2>/dev/null
cmd appops set com.android.vending RUN_IN_BACKGROUND allow 2>/dev/null
echo "== state =="
for p in com.google.android.gsf com.google.android.gms com.android.vending; do
  echo "-- $p"; dumpsys package $p 2>/dev/null | grep -E 'versionName|codePath|enabled=|stopped=' | head -3
done
