#!/bin/bash
# termux-install.sh —— 一次性部署"方案 B：Termux 自启"（之后开机不需要电脑、不需要 StepX Kit APK）
#
# 用法：bash scripts/mac/termux-install.sh [serial]
#
# 它做的事（幂等，可重复跑）：
#   1. 把 kit（kit.sh / launch.sh / gms 配置 XML）+ GMS 三件套推到 /data/local/tmp/stepx-kit/
#   2. 把 oneroot 套件（exp / one.sh / ko-syms / profile）推到 /data/local/tmp/oneroot/
#   3. 装 SukiSU Nova 管理器（没装的话）——点火要从它的 APK 里提取 .ko
#   4. 装 Termux:Boot（同源签名），写入 ~/.termux/boot/stepx-selfroot.sh + ~/selfroot.sh，并配置 StepOS hips_service 白名单
#   5. 开本机 adb 回环：setprop persist.adb.tcp.port 5555（persist，重启后仍在）
#
# 前提：USB adb 已连；手机已 root（su 可用，首次点火仍需电脑或 Shizuku 跑一次 oneroot）；
#       Termux 已安装（GitHub Releases 或 F-Droid，需与 Termux:Boot 同源签名），且内部已 pkg install android-tools。
set -u
SER="${1:-}"
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
KIT="$ROOT/scripts/device/stepx-kit"; GMSBIN="$ROOT/packages/gms"; OR="$ROOT/packages/oneroot"
ADB="adb"; [ -n "$SER" ] && ADB="adb -s $SER"

bash "$ROOT/packages/assemble.sh" >/dev/null
[ -f "$GMSBIN/product/priv-app/GmsCore/GmsCore.apk" ] || { echo "packages/gms 不完整，见 README"; exit 1; }
[ -f "$OR/exp" ] || { echo "packages/oneroot/exp 缺失"; exit 1; }
[ -f "$ROOT/packages/manager/sukisu-nova.apk" ] || { echo "packages/manager/sukisu-nova.apk 缺失"; exit 1; }
$ADB shell "su -c id" 2>/dev/null | grep -q uid=0 || { echo "需要 root（su）"; exit 1; }

echo "== 1/5 kit + GMS → /data/local/tmp/stepx-kit =="
$ADB shell "rm -rf /data/local/tmp/stepx-kit-stage; mkdir -p /data/local/tmp/stepx-kit-stage/gms" >/dev/null
( cd "$KIT" && tar cf - kit.sh launch.sh gms ) | $ADB shell "cd /data/local/tmp/stepx-kit-stage && tar xf -" 2>/dev/null
( cd "$GMSBIN" && tar cf - . ) | $ADB shell "cd /data/local/tmp/stepx-kit-stage/gms && tar xf -" 2>/dev/null
$ADB shell "su -c 'D=/data/local/tmp/stepx-kit; [ -d \$D/work ] && mv \$D/work /data/local/tmp/stepx-kit-stage/work; [ -d \$D/hal ] && mv \$D/hal /data/local/tmp/stepx-kit-stage/hal; rm -rf \$D; mv /data/local/tmp/stepx-kit-stage \$D; chown -R 0:0 \$D; chmod -R a+rX \$D; chmod 755 \$D/kit.sh \$D/launch.sh; ls \$D'" 2>/dev/null

echo "== 2/5 oneroot → /data/local/tmp/oneroot =="
$ADB shell "mkdir -p /data/local/tmp/oneroot" >/dev/null
( cd "$OR" && tar cf - . ) | $ADB shell "cd /data/local/tmp/oneroot && tar xf - && chmod 755 exp *.sh" 2>/dev/null
$ADB shell "ls /data/local/tmp/oneroot" 2>/dev/null | tr '\n' ' '; echo

echo "== 3/5 SukiSU Nova 管理器 =="
if $ADB shell "pm path com.sukisu.nova" 2>/dev/null | grep -q package; then echo "已安装"
else $ADB install -r -g "$ROOT/packages/manager/sukisu-nova.apk" 2>&1 | tail -1; fi

echo "== 4/5 Termux:Boot + 启动脚本 + StepOS 白名单 =="
TB_APK="$ROOT/packages/termux-boot.apk"
$ADB shell "pm path com.termux" >/dev/null 2>&1 || { echo "Termux 未安装。请先安装 Termux（GitHub Releases 或 F-Droid），再重跑"; exit 1; }
if ! $ADB shell "pm path com.termux.boot" 2>/dev/null | grep -q package; then
  if [ -f "$TB_APK" ]; then
    INST_OUT=$($ADB install -r -g "$TB_APK" 2>&1)
    echo "$INST_OUT" | tail -1
    if echo "$INST_OUT" | grep -q "INSTALL_FAILED_USER_RESTRICTED"; then
      $ADB push "$TB_APK" /sdcard/Download/TermuxBoot.apk >/dev/null
      echo "  StepOS USB 安装拦截触发，已推送至 /sdcard/Download/TermuxBoot.apk（请确认与 Termux 同源签名后在手机文件管理器点击安装）"
    fi
  else
    echo "termux-boot 未安装，且仓库没带 $TB_APK"
    echo "  → 请下载与 Termux 同源签名的 Termux:Boot APK（如 https://github.com/termux/termux-boot/releases 的 +github.debug.apk）放到手机 Download/ 安装，然后重跑"
    exit 1
  fi
fi
TU=$($ADB shell "stat -c %u /data/data/com.termux" 2>/dev/null | tr -d '\r')
[ -n "$TU" ] || { echo "读不到 Termux uid"; exit 1; }
$ADB push "$ROOT/scripts/termux/selfroot.sh" /data/local/tmp/selfroot.sh >/dev/null
$ADB push "$ROOT/scripts/termux/boot.sh" /data/local/tmp/stepx-selfroot.sh >/dev/null
$ADB shell "su -c 'H=/data/data/com.termux/files/home; mkdir -p \$H/.termux/boot; cp /data/local/tmp/selfroot.sh \$H/selfroot.sh; cp /data/local/tmp/stepx-selfroot.sh \$H/.termux/boot/stepx-selfroot.sh; chown -R $TU:$TU \$H/selfroot.sh \$H/.termux; chmod 755 \$H/selfroot.sh \$H/.termux/boot/stepx-selfroot.sh; ls -la \$H/.termux/boot/'"
$ADB shell "su -c '
service call hips_service 20 i32 1 i32 1 s16 android s16 com.termux.boot i32 1 >/dev/null
service call hips_service 20 i32 2 i32 1 s16 android s16 com.termux.boot i32 1 >/dev/null
service call hips_service 20 i32 2 i32 1 s16 com.termux.boot s16 com.termux i32 1 >/dev/null
service call hips_service 20 i32 2 i32 1 s16 \"*\" s16 com.termux i32 1 >/dev/null
dumpsys deviceidle whitelist +com.termux.boot >/dev/null 2>&1
dumpsys deviceidle whitelist +com.termux >/dev/null 2>&1
'"
echo "  已配置 hips_service IFW 放行规则与 deviceidle 白名单"
echo "  提示：Termux:Boot 装好后要手动打开一次「Termux:Boot」App 授权自启动（只需一次）"

echo "== 5/5 本机 adb 回环 =="
P=$($ADB shell "getprop persist.adb.tcp.port" 2>/dev/null | tr -d '\r')
if [ "$P" = "5555" ]; then echo "persist.adb.tcp.port 已是 5555"
else $ADB shell "su -c 'setprop persist.adb.tcp.port 5555; setprop service.adb.listen_addrs tcp:[::1]:5555; nohup setsid sh -c \"sleep 2; setprop ctl.restart adbd\" >/dev/null 2>&1 &'"; echo "已设 5555（adbd 将在 2s 后重启，USB 会话可能闪断）"; fi

cat <<EOF

完成。接下来：
  1. 手机上打开一次「Termux:Boot」App 授权（只需一次）
  2. StepOS「自启动管理」确认 Termux 与 Termux:Boot 均允许自启动（hips_service 规则已自动写入）
  3. 现在 root 已在 → 立刻验证：  adb shell su -c 'sh /data/local/tmp/stepx-kit/launch.sh gms'
     或等下次开机，Termux:Boot 会自动点火 + 挂载
  4. 看日志：  adb shell su -c 'cat /data/data/com.termux/files/home/selfroot.log'
EOF
