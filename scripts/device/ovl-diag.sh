#!/system/bin/sh
# Diagnose overlayfs EINVAL: try option variants, capture dmesg.
B=/data/local/tmp/ovl2
rm -rf $B; mkdir -p $B/lower $B/upper $B/work $B/mnt
echo a > $B/lower/a; echo b > $B/upper/b
try() {
  dmesg -C 2>/dev/null
  echo "-- mount $1"
  mount -t overlay overlay -o "$1" $B/mnt 2>&1 && { echo "   OK"; ls $B/mnt; umount $B/mnt; } 
  dmesg 2>/dev/null | tail -3
}
try "lowerdir=$B/lower,upperdir=$B/upper,workdir=$B/work"
try "lowerdir=$B/lower,upperdir=$B/upper,workdir=$B/work,index=off"
try "lowerdir=$B/lower,upperdir=$B/upper,workdir=$B/work,userxattr"
try "lowerdir=$B/lower,upperdir=$B/upper"
try "lowerdir=$B/lower"
echo "== /data mount opts =="
mount | grep -E ' on /data ' | head -2
echo "== xattr support on /data/local/tmp =="
touch $B/x; setfattr -n user.test -v 1 $B/x 2>&1 && echo "  user xattr OK" || echo "  user xattr FAIL"
getfattr -n user.test $B/x 2>&1 | head -2
rm -rf $B
