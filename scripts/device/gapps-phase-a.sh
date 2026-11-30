#!/system/bin/sh
# Phase A: stage GApps as system priv-apps via overlayfs (erofs lower + tmpfs upper). No framework restart here.
set -u
SRC=/data/local/tmp/gapps
B=/data/local/tmp/gapps-ovl          # mount point for tmpfs upper
U=$B/upper
W=$B/work

echo "== cleanup old state =="
umount /product 2>/dev/null; umount /system_ext 2>/dev/null
umount $B 2>/dev/null
rm -rf $B; mkdir -p $U $W

echo "== tmpfs upper (1G) =="
mount -t tmpfs -o size=1G tmpfs $B || { echo "FAIL tmpfs"; exit 1; }

echo "== copy gapps tree into upper =="
mkdir -p $U/product/priv-app/GmsCore $U/product/priv-app/Phonesky \
         $U/product/etc/permissions $U/product/etc/sysconfig $U/product/etc/default-permissions $U/product/framework \
         $U/system_ext/priv-app/GoogleServicesFramework $U/system_ext/etc/permissions
cp -f /data/local/tmp/gapps-extra/product-priv-app/GmsCore/GmsCore.apk      $U/product/priv-app/GmsCore/ 2>/dev/null || cp -f $SRC/GmsCore.apk $U/product/priv-app/GmsCore/ 2>/dev/null
cp -f /data/local/tmp/gapps-extra/product-priv-app/Phonesky/Phonesky.apk    $U/product/priv-app/Phonesky/ 2>/dev/null || cp -f $SRC/Phonesky.apk $U/product/priv-app/Phonesky/ 2>/dev/null
cp -f /data/local/tmp/gapps-extra/system_ext-priv-app/GoogleServicesFramework/GoogleServicesFramework.apk $U/system_ext/priv-app/GoogleServicesFramework/ 2>/dev/null || cp -f $SRC/GoogleServicesFramework.apk $U/system_ext/priv-app/GoogleServicesFramework/ 2>/dev/null
cp -f /data/local/tmp/gapps-extra/product-etc-permissions/*.xml            $U/product/etc/permissions/ 2>/dev/null
cp -f /data/local/tmp/gapps-extra/product-etc-sysconfig/*.xml              $U/product/etc/sysconfig/ 2>/dev/null
cp -f /data/local/tmp/gapps-extra/product-etc-default-permissions/*.xml    $U/product/etc/default-permissions/ 2>/dev/null
cp -f /data/local/tmp/gapps-extra/product-framework/*.jar                  $U/product/framework/ 2>/dev/null

echo "== labels =="
chcon -R u:object_r:system_file:s0 $U/product $U/system_ext 2>/dev/null || chcon -R u:object_r:system_file:s0 $U 2>/dev/null
find $U -name '*.apk' -o -name '*.xml' -o -name '*.jar' | head -5 | while read f; do echo "  $(ls -Z $f | awk '{print $5}') $f"; done

mkdir -p "$W/product" "$W/system_ext"
echo "== mount overlays =="
mount -t overlay overlay -o "lowerdir=/product,upperdir=$U/product,workdir=$W/product" /product 2>&1 || { echo "FAIL product overlay"; exit 2; }
mkdir -p $W/system_ext
mount -t overlay overlay -o "lowerdir=/system_ext,upperdir=$U/system_ext,workdir=$W/system_ext" /system_ext 2>&1 || { echo "FAIL system_ext overlay"; exit 3; }
echo "== verify merged view =="
ls -laZ /product/priv-app/GmsCore/ /product/priv-app/Phonesky/ /system_ext/priv-app/GoogleServicesFramework/ 2>&1 | head -8
ls /product/etc/permissions/ | grep -iE 'google|vending' 

echo "== uninstall user-app copies so they get rescanned as system apps =="
for p in com.google.android.gms com.android.vending com.google.android.gsf; do
  echo "-- $p"; pm uninstall $p 2>&1 | tail -2
done
echo "== pre-restart state =="
pm list packages | grep -E 'com.google.android.(gms|gsf)|com.android.vending' || echo "  none (expected)"
echo "PHASE_A_DONE"
