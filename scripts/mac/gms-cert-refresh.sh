#!/usr/bin/env bash
# 强制 GMS 重新向 Google 询问 Play 保护机制认证状态，并打印结果。
#
# 为什么需要它：认证结论（uncertified_status）由 Google 在 checkin 响应里下发，
# 写进 gservices.db 后带一个有效期（可能长达 75 天）。有效期内 GMS 不会再去问，
# 单纯 CHECKIN_NOW 也只会沿用旧值。所以流程必须是：删缓存 → 重启 GMS → 强制 checkin → 读新值。
#
# 用法：bash scripts/mac/gms-cert-refresh.sh
# 前提：USB adb 已连；手机已 root（su）；代理对 *.googleapis.com 可用。
set -u
PKG=com.google.android.gms
DB=/data/user/0/com.google.android.gms/databases/gservices.db
CTX=u:object_r:privapp_data_file:s0:c512,c768
T=$(mktemp -d)

echo "== 1/5 读取当前缓存 =="
adb exec-out "su -c 'cat $DB'" > "$T/gs.db"
[ -s "$T/gs.db" ] || { echo "读 db 失败（root 没给 adb shell？）"; exit 1; }
sqlite3 "$T/gs.db" "select name,value from main where name='android_id' or name like 'uncertified%';"

echo "== 2/5 删除 uncertified_status* 三行 =="
sqlite3 "$T/gs.db" "delete from main where name like 'uncertified_status%';"
sqlite3 "$T/gs.db" "vacuum;"
adb push "$T/gs.db" /data/local/tmp/gs.db >/dev/null || { echo "push 失败"; exit 1; }

echo "== 3/5 写回并重启 GMS =="
adb shell "su -c 'cp /data/local/tmp/gs.db $DB.new; chown \$(stat -c %u $DB):\$(stat -c %g $DB) $DB.new; chmod 660 $DB.new; chcon $CTX $DB.new; mv -f $DB.new $DB; rm -f $DB-journal $DB-wal $DB-shm; am force-stop $PKG; echo ok'"

echo "== 4/5 强制 checkin（最多等 60s）=="
adb shell "su -c 'am broadcast -a android.server.checkin.CHECKIN_NOW -p $PKG'" >/dev/null
ok=""
for i in $(seq 1 12); do
  sleep 5
  r=$(adb shell "logcat -d -b main 2>/dev/null" | grep -E 'Checkin Operation finished' | tail -1)
  case "$r" in
    *SUCCESS*) echo "$r" | cut -c1-110; ok=1; break ;;
    *FAILURE*) echo "$r" | cut -c1-110; echo "checkin 失败：多半是节点对 Google 不通（看上方日志里有没有 connection closed）"; break ;;
  esac
done
[ -z "$ok" ] && adb shell "logcat -d -b main 2>/dev/null" | grep -E 'Checkin failed:|NetworkError|ERR_CONNECTION' | tail -2 | cut -c1-160

echo "== 5/5 读取 Google 刚下发的结论 =="
sleep 3
adb exec-out "su -c 'cat $DB'" > "$T/after.db"
out=$(sqlite3 "$T/after.db" "select name,value from main where name like 'uncertified%';")
echo "$out"
case "$out" in
  *"uncertified_status|0"*) echo "✅ 已认证（uncertified_status=0）。手机上：清除 Google Play 商店数据 → 打开 Play → 设置 → 关于 → 应显示已认证。" ;;
  *"uncertified_status|1"*) echo "⏳ Google 仍判未认证。注册已被受理（账号里能看到该 ID），只能等后端生效，隔天再跑一次本脚本。" ;;
  "") echo "✅ 服务器没有下发 uncertified_status → 通常表示已认证。去 Play 商店确认。" ;;
  *) echo "状态未知，请把上面的输出发给我。" ;;
esac
rm -rf "$T"
