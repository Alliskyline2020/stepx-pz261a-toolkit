#!/data/data/com.termux/files/usr/bin/bash
# stepx-selfroot —— 在 Termux 里运行：点火 + 挂载 GMS，全程不碰电脑。
#
# 前提（一次性，首次部署需要电脑，见 scripts/termux/install.sh）：
#   * Termux + Termux:Boot 已装；pkg install android-tools（提供 adb）
#   * /data/local/tmp/stepx-kit/ 已就位（kit.sh + gms/ + launch.sh）
#   * /data/local/tmp/oneroot/ 已就位（exp + one.sh + ko-syms + profile）
#   * SukiSU Nova 管理器已安装（点火要从它的 APK 里提取 .ko）
#   * persist.adb.tcp.port=5555 已设（persist 属性，重启后仍有效）
#
# 工作原理：Termux 是普通 App，打不开 /dev/uhid（shell 域才行）。但它能跑 adb，
# 连到本机 adbd（Termux 的 adb 密钥在本 ROM 会被自动接受）→ 拿到 shell 域 → 点火 → shell→su 跑 kit.sh。
#
# 两道安全阀（缺一个就会触发 Rescue Party，弹"恢复出厂 / 再试一次"）：
#   1. 本脚本按 boot_id 做原子锁：framework 重启会把 Termux 杀掉、BOOT_COMPLETED 重播，第二次必须直接退出。
#   2. kit.sh restart_framework 自己也按 boot_id 加锁，任何调用方重复触发都跳过。
#   3. 启动时先 su -c id：本次开机已有 root 就不再点火，只补挂载。
export PREFIX=/data/data/com.termux/files/usr
export HOME=/data/data/com.termux/files/home
export PATH=$PREFIX/bin:$PATH
export LD_LIBRARY_PATH=$PREFIX/lib
export TMPDIR=$PREFIX/tmp
LOG=$HOME/selfroot.log
SERIAL=emulator-5554
KIT=/data/local/tmp/stepx-kit
KITLOG=$KIT/kit.log
mkdir -p "$TMPDIR"
log(){ echo "$(date '+%F %T') $*" | tee -a "$LOG"; }

# ---------- 0. 本次开机只跑一次（mkdir 是原子的；-f 检查在 Termux:Boot 并行启动下有竞态）----------
BOOTID=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null || date +%s)
LOCK=$HOME/.selfroot-$BOOTID
if ! mkdir "$LOCK" 2>/dev/null; then
  echo "$(date '+%F %T') already ran this boot ($BOOTID); skip" >> "$LOG"; exit 0
fi
ls -dt "$HOME"/.selfroot-* 2>/dev/null | tail -n +3 | xargs rm -rf 2>/dev/null   # 只留最近 2 次
termux-wake-lock >/dev/null 2>&1
log "=== selfroot start (uid=$(id -u)) boot=$BOOTID tcpport=$(getprop persist.adb.tcp.port) ==="

# ---------- 1. 本机 adb 回环 ----------
transport(){ adb start-server >/dev/null 2>&1; local n=0; until adb devices 2>/dev/null | grep -qE "^${SERIAL}[[:space:]]+device"; do sleep 1; n=$((n+1)); [ $n -gt 120 ] && return 1; done; return 0; }
transport || { log "FAIL: 连不上本机 adbd。确认 persist.adb.tcp.port=5555（adb shell getprop persist.adb.tcp.port）"; exit 1; }
log "adb transport ok; remote=$(adb -s $SERIAL shell 'id -u; cat /proc/self/attr/current' 2>/dev/null | tr '\n' ' ')"
adb -s $SERIAL shell "[ -x '$KIT/kit.sh' ]" 2>/dev/null || { log "FAIL: $KIT/kit.sh 不存在。首次部署需要电脑推一次 kit 目录（scripts/mac/push-kit.sh）"; exit 1; }
adb -s $SERIAL shell "[ -x /data/local/tmp/oneroot/exp ]" 2>/dev/null || { log "FAIL: /data/local/tmp/oneroot/exp 不存在。首次部署需要电脑推一次 oneroot 套件"; exit 1; }

# ---------- 2. 点火（已有 root 则跳过）----------
have_root(){ [ "$(adb -s $SERIAL shell 'su -c id' 2>/dev/null | grep -c 'uid=0')" = 1 ]; }
if have_root; then
  log "root already present this boot; skip fire"
else
  log "firing exploit (real_cred / uhid / cpu7) ... 点火期间不要碰屏幕（最长 3 分钟）"
  OUT=$(adb -s $SERIAL shell "cd /data/local/tmp/oneroot && MGR=com.sukisu.nova MODE=real_cred SPRAY_BACK=uhid SPRAY=256 SPREAD=300 CPU=7 sh ./one.sh" 2>&1)
  echo "$OUT" >> "$LOG"
  if echo "$OUT" | grep -q 'RESULT=OK'; then log "fire: OK"
  elif echo "$OUT" | grep -q 'NEED_REBOOT'; then log "fire: NEED_REBOOT (本次开机已点过；重启后再试)"; exit 2
  else log "fire: FAILED（正常现象，成功率不是 100%；重启手机再试）"; exit 3; fi
  transport
  have_root || { log "FAIL: 点火返回 OK 但 su 不可用"; exit 3; }
fi
log "su: $(adb -s $SERIAL shell 'su -c id' 2>/dev/null)"

# ---------- 3. 等 PMS 稳定再动 framework ----------
# 开机头 ~75s 内 PMS 正在首扫 / dexopt，此时 kill system_server 是 Rescue Party 的主要来源。
UP=$(adb -s $SERIAL shell 'cut -d. -f1 /proc/uptime' 2>/dev/null | tr -d '\r'); UP=${UP:-0}; [ "$UP" -lt 75 ] && { log "waiting for uptime>=75s (now ${UP}s)"; sleep $((75 - UP)); }

# ---------- 4. kit.sh gms，脱离 adbd 会话在设备侧跑 ----------
# framework 重启会掐断 adbd 会话 → 子进程组被杀。launch.sh 用 setsid 脱离，并把 run.log 镜像到 /data/local/tmp 供本脚本轮询。
adb -s $SERIAL shell "su -c 'setsid nohup sh $KIT/launch.sh gms /data/local/tmp/stepx-kit/run.mirror.log >/dev/null 2>&1 </dev/null &'" >/dev/null 2>&1
log "kit.sh gms launched detached; framework will restart once, this Termux session may drop"

# ---------- 5. 轮询结果（最多 ~4 分钟；framework 重启后要重建 transport）----------
n=0; RESULT=""
while [ $n -lt 120 ]; do
  sleep 2; n=$((n+1))
  L=$(adb -s $SERIAL shell "su -c 'cat $KITLOG'" 2>/dev/null | tail -5)
  # kit.log 是追加的：看最近几行里本次的最终结论
  if echo "$L" | grep -q 'RESULT=OK gms\|RESULT=OK all'; then RESULT=OK; break; fi
  if echo "$L" | grep -q 'RESULT=FAIL'; then RESULT=FAIL; break; fi
  [ $((n % 10)) -eq 0 ] && transport
done
if [ "$RESULT" = OK ]; then log "GMS: OK (after $((n*2))s)"
elif [ "$RESULT" = FAIL ]; then log "GMS: FAILED (see $KITLOG)"; exit 4
else log "GMS: timeout（可能是 framework 重启后 transport 没恢复；手动看 $KITLOG）"; exit 5; fi
