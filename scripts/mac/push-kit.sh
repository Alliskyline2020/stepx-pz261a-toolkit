#!/bin/bash
# push-kit.sh —— 把 stepx-kit（脚本 + GMS 包）安装到手机 /data/local/tmp/stepx-kit/
# 用法：bash scripts/mac/push-kit.sh [serial]
# 需要：手机已 root（ksu su 可用）；GMS 二进制已放在 app/vendor/gms/（见 README）
set -u
SER="${1:-ZYPZ261A01M68R0002G}"
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
KIT="$ROOT/scripts/device/stepx-kit"; GMSBIN="$ROOT/app/vendor/gms"
[ -f "$GMSBIN/product/priv-app/GmsCore/GmsCore.apk" ] || { echo "GMS binaries missing under $GMSBIN (download from the release, see README)"; exit 1; }
STAGE=/data/local/tmp/stepx-kit-stage
adb -s "$SER" shell "rm -rf $STAGE; mkdir -p $STAGE/gms" >/dev/null
( cd "$KIT" && tar cf - kit.sh gms ) | adb -s "$SER" shell "cd $STAGE && tar xf -" 2>/dev/null
( cd "$GMSBIN" && tar cf - . ) | adb -s "$SER" shell "cd $STAGE/gms && tar xf -" 2>/dev/null
adb -s "$SER" shell "su -c 'rm -rf /data/local/tmp/stepx-kit && mv $STAGE /data/local/tmp/stepx-kit && chown -R 0:0 /data/local/tmp/stepx-kit && chmod -R a+rX /data/local/tmp/stepx-kit && chmod 755 /data/local/tmp/stepx-kit/kit.sh && ls /data/local/tmp/stepx-kit /data/local/tmp/stepx-kit/gms/product/priv-app'"
echo "installed. Now: adb shell su -c 'sh /data/local/tmp/stepx-kit/kit.sh all'"
