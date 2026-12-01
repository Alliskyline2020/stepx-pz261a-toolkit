# StepX Kit（APK）

手机端一键：安装 SukiSU Nova → 点火（Shizuku / shell 域）→ 安装套件 → 挂载 GMS。纯 Java、framework-only、无 AndroidX。

## 构建

```bash
# 1) 放二进制（不入库，见根目录 README §7）
#    app/vendor/gms/product/priv-app/{GmsCore/GmsCore.apk,Phonesky/Phonesky.apk}
#    app/vendor/gms/system_ext/priv-app/GoogleServicesFramework/GoogleServicesFramework.apk
#    app/vendor/sukisu-nova.apk
#    app/vendor/oneroot/{exp,one.sh,finish.sh,prepko.sh,fix.sh,ko-syms-*.txt,profile.*.json}
# 2) 构建（需要 JDK 17+ 与 Android SDK build-tools / platforms;android-33）
bash app/build.sh        # → dist/StepXKit.apk（约 300 MB）
adb install -r dist/StepXKit.apk
```
构建时 `build.sh` 会自动下载 Shizuku api/provider（Maven Central）和 R8 8.3.37（Google Maven）；可设 `https_proxy`。SDK 33 自带的 d8 3.3 处理 Shizuku 的 class 会 NPE，所以优先用 `app/vendor/r8/r8.jar`。

## 运行逻辑

| 步骤 | 做法 | 需要 |
| --- | --- | --- |
| ① 释放资源 | 把 assets 里的 kit / gms / oneroot / manager 解到应用私有目录 | — |
| ② 安装 SukiSU Nova | Shizuku 可用 → `pm install -r -g` 静默；否则系统 PackageInstaller（需允许“安装未知应用”） | Shizuku 或用户点一下 |
| ③ 点火 | 把 `exp`（nativeLibraryDir/libstepx_exp.so）和 oneroot 脚本复制到 `/data/local/tmp/oneroot/`，经 Shizuku 以 **shell 域** 运行 `one.sh`（`MODE=real_cred SPRAY_BACK=uhid`） | Shizuku（无线调试） |
| ④ 套件 + GMS | `install.sh`（复制 kit 到 `/data/local/tmp/stepx-kit`，现场生成 HAL 补丁）→ `kit.sh gms` | root（App 自身 `su` 需在 SukiSU Nova 授权；否则自动经 Shizuku → shell → su） |

- App 自身域（`untrusted_app`）**打不开 `/dev/uhid`**（已实测 FileNotFoundException），所以 ③ 必须用 Shizuku 或电脑 adb。
- KernelSU 不弹 root 请求框，App 自己的 `su` 要在 SukiSU Nova 里手动允许；用 Shizuku 路径则不需要。
- 开机自启：`BootReceiver` 在 BOOT_COMPLETED 后 20s 若有 root 自动 `kit.sh gms`。
- 签名密钥 `app/keystore/stepxkit.jks`（已入库，便于覆盖安装；密码 `stepxkit2026`，可自行替换）。

## 排错

- 状态栏 `GmsCore 域名解析: FAIL` → 代理 DNS 问题，见根目录 README §4.2。
- 「一键完成」停在 ③ 且提示 NEED_REBOOT → 本次开机已点火过一次，重启再按。
- 停在 ② → 没允许“安装未知应用”，系统会自动打开设置页；或直接用 Shizuku。
