#!/data/data/com.termux/files/usr/bin/sh
# Termux:Boot 的启动脚本：放到 ~/.termux/boot/stepx-selfroot.sh
# Termux:Boot 在 BOOT_COMPLETED 时以 Termux 身份执行 ~/.termux/boot/ 下的所有脚本。
termux-wake-lock 2>/dev/null
exec /data/data/com.termux/files/usr/bin/bash /data/data/com.termux/files/home/selfroot.sh
