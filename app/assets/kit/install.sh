#!/system/bin/sh
# 由 StepX Kit APK 以 root 调用：sh install.sh <APK 内 kit 目录>
# 把 kit.sh + gms 包装到 /data/local/tmp/stepx-kit，保留上次的 work/hal（避免重复复制 370MB），并现场生成 HAL 补丁库。
SRC=${1:?src}; DST=/data/local/tmp/stepx-kit
[ -f "$SRC/kit.sh" ] || { echo "RESULT=FAIL no kit.sh in $SRC"; exit 1; }
rm -rf "$DST.new"; mkdir -p "$DST.new/gms"
cp -f "$SRC/kit.sh" "$DST.new/kit.sh"; cp -a "$SRC/gms/." "$DST.new/gms/"
[ -d "$DST/work" ] && mv "$DST/work" "$DST.new/work"
[ -d "$DST/hal" ]  && mv "$DST/hal"  "$DST.new/hal"
rm -rf "$DST"; mv "$DST.new" "$DST"
chown -R 0:0 "$DST"; chmod -R a+rX "$DST"; chmod 755 "$DST/kit.sh"
echo "installed to $DST"; ls "$DST" "$DST/gms/product/priv-app"
sh "$DST/kit.sh" hal-patch
