#!/system/bin/sh
# Read-only: GMS readiness probe on StepOS
echo "== installed google-ish packages =="
pm list packages 2>/dev/null | grep -iE 'google|gms|vending|gsf|microg|gbox' || echo "  (none)"
echo "== users / settings =="
getprop ro.product.name; getprop ro.build.version.release; getprop ro.build.version.sdk
echo "== permission whitelists mentioning gms =="
grep -rl 'com.google.android.gms' /system/etc/permissions /system/etc/sysconfig /product/etc/permissions /product/etc/sysconfig /system_ext/etc/permissions 2>/dev/null | head -20
echo "== privapp allowlist existence =="
ls /system/etc/permissions/ 2>/dev/null | grep -iE 'google|gms|privapp' | head -20
echo "== blocked/disabled package list =="
getprop | grep -iE 'block|disable|gms|google' | head -10
pm get-install-location 2>/dev/null
echo "== SELinux/Play sideload gate: package verifier =="
settings get global package_verifier_enable 2>/dev/null
settings get global verifier_verify_adb_installs 2>/dev/null
echo "== module dirs (KernelSU live?) =="
ls -ld /data/adb /data/adb/modules 2>&1 | head -3
grep -E '^(kernelsu|dshtestx) ' /proc/modules 2>/dev/null | head -2
echo "== free space on /data =="
df -h /data | tail -1
