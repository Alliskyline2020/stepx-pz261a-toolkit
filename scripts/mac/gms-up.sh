#!/bin/bash
# gms-up.sh —— Mac 侧编排：手机通过 USB 连上后自动 点火 → kit.sh all（HAL 补丁 + GMS + 重启 framework）
#   bash gms-up.sh --once     只跑一次（手动）
#   bash gms-up.sh            常驻循环（由 LaunchAgent 拉起，见 install-launch-agent.sh）
export PATH=/opt/homebrew/bin:/Users/alli/Library/Android/sdk/platform-tools:/usr/local/bin:/usr/bin:/bin
SER="${SER:-ZYPZ261A01M68R0002G}"; KIT=/data/local/tmp/stepx-kit/kit.sh
LOG="${LOG:-$HOME/Desktop/agent/apst/gms-up.log}"; ONCE=0; [ "${1:-}" = "--once" ] && ONCE=1
say(){ echo "$(date '+%F %T') $*" | tee -a "$LOG"; }
notify(){ osascript -e "display notification \"$2\" with title \"StepX Kit\" subtitle \"$1\"" >/dev/null 2>&1; }

once(){
  adb -s "$SER" wait-for-device >/dev/null 2>&1 || return 1
  n=0; while [ "$(adb -s "$SER" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" != 1 ] && [ $n -lt 60 ]; do sleep 3; n=$((n+1)); done
  [ $n -ge 60 ] && return 1
  sleep 60   # 点火在开机 1 分钟后成功率更高
  if ! adb -s "$SER" shell "su -c id" 2>/dev/null | grep -q "uid=0"; then
    say "点火 (uhid/real_cred)…"
    OUT=$(adb -s "$SER" shell "SPRAY_BACK=uhid MODE=real_cred sh /data/local/tmp/oneroot/one.sh" 2>&1)
    say "one.sh: $(echo "$OUT" | grep -E 'RESULT=|NEED_REBOOT' | tr '\n' ' ')"
    echo "$OUT" | grep -q "RESULT=OK" || { notify "点火未成功" "重启手机后重新插线"; return 1; }
  fi
  adb -s "$SER" shell "ls $KIT" >/dev/null 2>&1 || { say "手机上没有 stepx-kit，先运行 scripts/mac/push-kit.sh"; return 1; }
  say "kit.sh all …"
  OUT=$(adb -s "$SER" shell "su -c 'sh $KIT all'" 2>&1 | tr -d '\r'); say "$OUT"
  if echo "$OUT" | grep -q "RESULT=OK"; then notify "GMS 已就绪" "$(date +%H:%M)"; else notify "GMS 失败" "$(echo "$OUT" | grep -oE 'RESULT=FAIL.*' | tail -1)"; fi
}
if [ $ONCE = 1 ]; then once; exit $?; fi
say "=== gms-up 常驻启动（$SER）==="
while true; do once; sleep 120; done
