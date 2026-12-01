#!/bin/bash
# 重组被切分的 GmsCore.apk（GitHub 单文件 100MB 限制）。其余 APK 在仓库里是完整文件。
set -e; cd "$(dirname "$0")/gms/product/priv-app/GmsCore"
if [ ! -f GmsCore.apk ]; then cat GmsCore.apk.part-* > GmsCore.apk; fi
echo "GmsCore.apk: $(stat -f%z GmsCore.apk 2>/dev/null || stat -c%s GmsCore.apk) bytes"
