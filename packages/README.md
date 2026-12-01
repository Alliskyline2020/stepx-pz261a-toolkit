# packages/ —— 方案所需的安装包与套件（随仓库分发）

| 文件 | 说明 |
| --- | --- |
| `gms/product/priv-app/GmsCore/GmsCore.apk.part-*` | MindTheGapps 16.0.0（2026-10-23）的 GmsCore，196 MB，因 GitHub 单文件 100 MB 限制按 95 MB 切成 3 段；`bash packages/assemble.sh` 重组为 `GmsCore.apk`（重组文件不入库） |
| `gms/product/priv-app/Phonesky/Phonesky.apk` | Google Play 商店 45.7.17 |
| `gms/system_ext/priv-app/GoogleServicesFramework/GoogleServicesFramework.apk` | GSF |
| `manager/sukisu-nova.apk` | SukiSU Nova v3.0.0（KernelSU 管理器，提供 ksud 与内嵌 LKM），点火前必须已安装 |
| `oneroot/` | 临时 root 套件：`exp`（CVE-2026-99491）、`one.sh`/`prepko.sh`/`finish.sh`/`fix.sh`、`ko-syms-nova.txt`、`profile.com.sukisu.nova.json` |

用途：`app/build.sh` 把它们打进 StepX Kit APK；`scripts/mac/push-kit.sh` 把 GMS 部分推到手机 `/data/local/tmp/stepx-kit/gms/`。
来源：MindTheGapps 发布包、SukiSU Nova Releases；oneroot 为本仓库作者的提权套件。仅用于自有设备。
