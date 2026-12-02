#!/system/bin/sh
# 由 StepX Kit APK 以 root 调用：sh install.sh <APK 内 kit 目录>
# 把 kit.sh + launch.sh + gms 包装到 /data/local/tmp/stepx-kit，保留上次的 work/hal（避免重复复制 370MB）。
# HAL 补丁由 kit.sh gms 负责（补丁只和软重启有关，与"只装套件"无关）。
SRC=${1:?src}; DST=/data/local/tmp/stepx-kit
[ -f "$SRC/kit.sh" ] || { echo "RESULT=FAIL no kit.sh in $SRC"; exit 1; }
[ -f "$SRC/launch.sh" ] || { echo "RESULT=FAIL no launch.sh in $SRC"; exit 1; }
rm -rf "$DST.new"; mkdir -p "$DST.new/gms"
cp -f "$SRC/kit.sh" "$SRC/launch.sh" "$DST.new/"
cp -a "$SRC/gms/." "$DST.new/gms/"
[ -d "$DST/work" ] && mv "$DST/work" "$DST.new/work"
[ -d "$DST/hal" ]  && mv "$DST/hal"  "$DST.new/hal"
rm -rf "$DST"; mv "$DST.new" "$DST"
chown -R 0:0 "$DST"; chmod -R a+rX "$DST"; chmod 755 "$DST/kit.sh" "$DST/launch.sh"
echo "installed to $DST"; ls "$DST" "$DST/gms/product/priv-app"
