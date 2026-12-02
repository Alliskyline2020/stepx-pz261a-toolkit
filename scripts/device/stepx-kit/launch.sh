#!/system/bin/sh
# 用法：setsid nohup sh launch.sh <kit.sh 子命令> [镜像日志路径] &
# 在设备侧脱离调用方会话运行 kit.sh（framework 重启会掐断 adbd 会话并回收子进程组，kit.sh 必须活过那一下）。
# 每 2s 把 run.log 镜像到第 2 个参数（调用方可能读不到 /data/local/tmp，但能读到 /sdcard 或自己的目录）。
SUB=${1:-gms}
LOG=${2:-}
D=/data/local/tmp/stepx-kit
rm -f "$D/run.log" "$LOG" 2>/dev/null
if [ -n "$LOG" ]; then ( while :; do cp "$D/run.log" "$LOG" 2>/dev/null; sleep 2; done ) & MIRROR=$!; fi
sh "$D/kit.sh" "$SUB" > "$D/run.log" 2>&1
[ -n "$LOG" ] && { kill $MIRROR 2>/dev/null; cp "$D/run.log" "$LOG" 2>/dev/null; }
