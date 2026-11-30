#!/system/bin/sh
# Read-only dump of boot-chain partitions (run as root). Writes only to /sdcard/dump.
OUT=/sdcard/dump
mkdir -p $OUT
echo "== partitions =="
for p in abl abl_a abl_b efisp efisp_a efisp_b xbl xbl_a xbl_b xbl_config xbl_config_a xbl_config_b xbl_ramdump devinfo persist misc boot_control vm_data aop aop_a aop_b cpucp cpucp_a cpucp_b; do
  n=/dev/block/by-name/$p
  if [ -e "$n" ]; then
    sz=$(blockdev --getsize64 "$n" 2>/dev/null)
    echo "$p $sz $(readlink -f $n)"
  fi
done
echo "== all by-name entries =="
ls /dev/block/by-name/ | tr '\n' ' '
echo
echo "== dump =="
for p in abl_a abl_b efisp efisp_a efisp_b xbl_a xbl_b xbl_config_a xbl_config_b devinfo misc boot_control; do
  n=/dev/block/by-name/$p
  if [ -e "$n" ]; then
    dd if=$n of=$OUT/$p.img bs=1M 2>/dev/null && echo "ok $p $(stat -c %s $OUT/$p.img)"
  fi
done
chmod -R 666 $OUT/*.img 2>/dev/null
sync
ls -la $OUT/ | grep -E 'abl|efisp|xbl|devinfo|misc|boot_control'
