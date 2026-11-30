#!/system/bin/sh
# Read-only-ish probe: overlayfs support + mount capability from ksu domain, plus mount layout of /product /system_ext.
echo "== filesystems =="
grep -E 'overlay|f2fs|ext4' /proc/filesystems
echo "== build type =="
getprop ro.build.type; getprop ro.debuggable
echo "== current mounts for /product,/system_ext,/system =="
mount | grep -E ' on (/product|/system_ext|/system|/vendor) ' | head -6
echo "== labels =="
ls -ldZ /product /system_ext /product/priv-app /product/etc/permissions /system_ext/priv-app 2>&1 | head -6
ls -laZ /product/etc/permissions/*.xml 2>/dev/null | head -3
echo "== scratch overlay mount test =="
B=/data/local/tmp/ovltest
rm -rf $B; mkdir -p $B/lower $B/upper $B/work $B/mnt
echo lower-a > $B/lower/a.txt
echo upper-b > $B/upper/b.txt
if mount -t overlay overlay -o lowerdir=$B/lower,upperdir=$B/upper,workdir=$B/work $B/mnt 2>&1; then
  echo "  mount rc=0"; ls $B/mnt; cat $B/mnt/a.txt $B/mnt/b.txt
  umount $B/mnt && echo "  umount ok"
else
  echo "  mount FAILED"
fi
rm -rf $B
echo "== can we bind-mount onto /product (dry test: bind /product onto a scratch dir)? =="
mkdir -p /data/local/tmp/bindtest 2>/dev/null
if mount --bind /product /data/local/tmp/bindtest 2>&1; then echo "  bind ok"; ls /data/local/tmp/bindtest | head -3; umount /data/local/tmp/bindtest; else echo "  bind FAILED"; fi
rmdir /data/local/tmp/bindtest 2>/dev/null
echo "== free space /data =="
df -h /data | tail -1
