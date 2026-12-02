#!/system/bin/sh
# app-domain-uhid-probe.sh —— 判定“纯手机、无需 Shizuku/电脑”的点火是否可行（只读探测，root 运行）
#   adb shell su -c sh /data/local/tmp/app-domain-uhid-probe.sh
# 两条路：
#   A) 旧 targetSdk 的 App 域（untrusted_app_25/27/29）能否打开 /dev/uhid → 能则 APK 自身即可点火（targetSdk 降到对应版本）
#   B) OpenClaw 开机 root 钩子（zygote 域）能否打开 /dev/uhid 并执行 zygote_exec 程序 → 能则每次开机全自动
echo "== /dev/uhid =="; ls -laZ /dev/uhid
echo "== A) app domains =="
for d in untrusted_app_25 untrusted_app_27 untrusted_app_29 untrusted_app_30 untrusted_app_32; do
  printf "%-20s " "$d"
  runcon u:r:$d:s0:c512,c768 /system/bin/sh -c 'exec 3<>/dev/uhid && echo UHID_OK || echo UHID_FAIL; echo " ctx=$(cat /proc/self/attr/current)"' 2>&1 | tr '\n' ' '
  echo
done
echo "== B) zygote domain via OpenClaw chroot (dash, openclaw_exec) =="
R=/mnt/openclaw/rootfs
cat > $R/tmp/stepx_probe.sh <<'EOF'
echo "ctx=$(cat /proc/self/attr/current) uid=$(id -u)"
grep -E '^(CapEff|CapBnd)' /proc/self/status | tr '\n' ' '; echo
exec 3<>/dev/uhid && echo "UHID_OK" || echo "UHID_FAIL"
echo "- escape test: chroot /proc/1/root (needs sys_chroot)"
chroot /proc/1/root /bin/true 2>&1 && echo "CHROOT_ESC_OK" || echo "CHROOT_ESC_FAIL"
EOF
chown 0:0 $R/tmp/stepx_probe.sh; chmod 755 $R/tmp/stepx_probe.sh
runcon u:r:zygote:s0 /system/bin/chroot $R /bin/sh /tmp/stepx_probe.sh 2>&1
echo "- direct exec of relabelled script (zygote_exec):"
chcon u:object_r:zygote_exec:s0 $R/tmp/stepx_probe.sh 2>/dev/null
runcon u:r:zygote:s0 /system/bin/chroot $R /tmp/stepx_probe.sh 2>&1 | head -4
rm -f $R/tmp/stepx_probe.sh
echo "== AVC (last 2 min, app/zygote + uhid/exec) =="
dmesg | grep -iE 'avc: *denied' | grep -iE 'untrusted_app|scontext=u:r:zygote' | grep -iE 'uhid|entrypoint|chroot|system_chroot' | tail -8
