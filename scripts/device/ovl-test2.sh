#!/system/bin/sh
# Test overlay with erofs lower + tmpfs upper/work (the real config shape).
B=/data/local/tmp/ovl3
rm -rf $B; mkdir -p $B/lower $B/tm $B/mnt
mount --bind /product/etc/permissions $B/lower && echo "bind lower(erofs) ok"
mount -t tmpfs -o size=512M tmpfs $B/tm && echo "tmpfs ok"
mkdir -p $B/tm/upper $B/tm/work
echo "x" > $B/tm/upper/added.txt
dmesg -C 2>/dev/null
if mount -t overlay overlay -o "lowerdir=$B/lower,upperdir=$B/tm/upper,workdir=$B/tm/work" $B/mnt; then
  echo "OVERLAY OK"; ls $B/mnt | head -5; ls $B/mnt/added.txt && echo "  merged view ok"
  umount $B/mnt
else
  echo "OVERLAY FAILED"; dmesg | tail -3
fi
umount $B/tm 2>/dev/null; umount $B/lower 2>/dev/null
echo "== also test CI-capable lower from /data (should fail as before) with tmpfs upper =="
mkdir -p $B/l2; echo y > $B/l2/f
mount -t tmpfs -o size=64M tmpfs $B/tm2 2>/dev/null || mkdir -p $B/tm2
mkdir -p $B/tm2/up $B/tm2/wk
mount -t overlay overlay -o "lowerdir=$B/l2,upperdir=$B/tm2/up,workdir=$B/tm2/wk" $B/mnt 2>&1 && { echo "  (unexpected) ok"; umount $B/mnt; }
dmesg | tail -2
umount $B/tm2 2>/dev/null
rm -rf $B
