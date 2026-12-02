#!/bin/bash
# build.sh —— 用 SDK 自带工具（aapt2 + javac + d8 + apksigner）直接构建 StepXKit.apk，不依赖 Gradle
# 用法：bash app/build.sh
# 需要：ANDROID_HOME（或 ~/Library/Android/sdk）含 build-tools 与 platforms/android-33；JDK 17+（默认 /opt/homebrew/opt/openjdk）
# 二进制来源：仓库 packages/（GMS 三件套、SukiSU Nova、oneroot 套件）；R8 / Shizuku 库按需自动下载到 app/vendor/r8 与 app/libs
set -euo pipefail
APP="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$APP/.." && pwd)"
SDK="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
[ -d "$SDK" ] || SDK="${ANDROID_SDK_ROOT:-/opt/homebrew/share/android-commandlinetools}"
BT="$(ls -d "$SDK"/build-tools/* | sort -V | tail -1)"; PLAT="$SDK/platforms/android-33/android.jar"
JAVA_HOME="${JAVA_HOME:-/opt/homebrew/opt/openjdk/libexec/openjdk.jdk/Contents/Home}"; [ -d "$JAVA_HOME" ] || JAVA_HOME="$(dirname "$(dirname "$(readlink -f "$(which javac)")")")"
export PATH="$JAVA_HOME/bin:$BT:$PATH"
echo "build-tools: $BT"; echo "jdk: $JAVA_HOME"; javac -version

PKG="$ROOT/packages"; bash "$PKG/assemble.sh" >/dev/null   # 重组被切分的 GmsCore.apk
[ -f "$PKG/gms/product/priv-app/Phonesky/Phonesky.apk" ] || { echo "packages/ 不完整，见 README §7"; exit 1; }
[ -f "$PKG/oneroot/exp" ] || { echo "packages/oneroot 缺失，见 README §7"; exit 1; }

B="$APP/build"; rm -rf "$B"; mkdir -p "$B/apk/assets/kit/gms" "$B/apk/assets/oneroot" "$B/apk/lib/arm64-v8a" "$B/obj" "$B/dex" "$ROOT/dist"
# --- assets ---
cp "$ROOT/scripts/device/stepx-kit/kit.sh" "$ROOT/scripts/device/stepx-kit/launch.sh" "$APP/assets/kit/install.sh" "$B/apk/assets/kit/"
cp -a "$ROOT/scripts/device/stepx-kit/gms/." "$B/apk/assets/kit/gms/"
cp -a "$PKG/gms/." "$B/apk/assets/gms/"; rm -f "$B"/apk/assets/gms/product/priv-app/GmsCore/GmsCore.apk.part-*
mkdir -p "$B/apk/assets/manager"; cp -f "$PKG/manager/sukisu-nova.apk" "$B/apk/assets/manager/"
# oneroot 套件：让 one.sh 允许覆盖 D / EXP / LOG，便于在 App 进程内实验
cp -a "$PKG/oneroot/." "$B/apk/assets/oneroot/"
sed -i.bak -e 's#^D=/data/local/tmp/oneroot#D=${D:-/data/local/tmp/oneroot}#' \
           -e 's#^LOG=/sdcard/Download/DSH-Go/nova-exp.log#LOG=${LOG:-/sdcard/Download/DSH-Go/nova-exp.log}#' \
           -e 's#^: > "\$LOG" 2>/dev/null#mkdir -p "$(dirname "$LOG")" 2>/dev/null; : > "$LOG" 2>/dev/null#' \
           -e 's#timeout 180 \./exp #timeout 180 "${EXP:-./exp}" #' "$B/apk/assets/oneroot/one.sh"
rm -f "$B/apk/assets/oneroot/one.sh.bak"
grep -q 'D=${D:-' "$B/apk/assets/oneroot/one.sh" || { echo "one.sh 补丁失败"; exit 1; }
cp "$PKG/oneroot/exp" "$B/apk/lib/arm64-v8a/libstepx_exp.so"   # App 数据目录禁止 exec，必须走 nativeLibraryDir
# --- resources + manifest ---
aapt2 compile --dir "$APP/res" -o "$B/res.zip"
# TARGET_SDK 可调：若 app-domain-uhid-probe.sh 证明旧 targetSdk 的 App 域能开 /dev/uhid，则 TARGET_SDK=25/27/29 即可纯手机点火
TARGET_SDK="${TARGET_SDK:-33}"
sed -e "s/android:targetSdkVersion=\"[0-9]*\"/android:targetSdkVersion=\"$TARGET_SDK\"/" "$APP/AndroidManifest.xml" > "$B/AndroidManifest.xml"
aapt2 link -o "$B/base.apk" -I "$PLAT" --manifest "$B/AndroidManifest.xml" -R "$B/res.zip" --auto-add-overlay
# --- shizuku libs (Apache-2.0, Maven Central)，缺则经代理下载 ---
mkdir -p "$APP/libs"
for a in api aidl shared provider; do
  if [ ! -f "$APP/libs/shizuku-$a.jar" ]; then
    curl -sSL -m 120 ${https_proxy:+-x "$https_proxy"} -o "$B/$a.aar" "https://repo1.maven.org/maven2/dev/rikka/shizuku/$a/13.1.5/$a-13.1.5.aar"
    unzip -q -o "$B/$a.aar" classes.jar -d "$B/$a" && cp "$B/$a/classes.jar" "$APP/libs/shizuku-$a.jar"
  fi
done
# --- java + aidl ---
[ -f "$APP/vendor/r8/r8.jar" ] || { mkdir -p "$APP/vendor/r8"; curl -sSL -m 300 ${https_proxy:+-x "$https_proxy"} -o "$APP/vendor/r8/r8.jar" "https://dl.google.com/dl/android/maven2/com/android/tools/r8/8.3.37/r8-8.3.37.jar"; }
mkdir -p "$B/gen"; aidl --lang java -I "$APP/src" -o "$B/gen" "$APP/src/com/alliskyline/stepxkit/IStepXShell.aidl"
find "$APP/src" "$B/gen" -name '*.java' > "$B/sources.txt"
CP="$PLAT:$APP/libs/shizuku-api.jar:$APP/libs/shizuku-aidl.jar:$APP/libs/shizuku-shared.jar:$APP/libs/shizuku-provider.jar"
javac --release 11 -encoding UTF-8 -classpath "$CP" -d "$B/obj" @"$B/sources.txt"
# 把 shizuku 的 api/aidl/shared/provider 四个制品的 class 并进同一个 jar（api 依赖 aidl+shared，缺 aidl 则运行时 NoClassDefFoundError: moe.shizuku.server.*）
(cd "$B/obj" && for a in api aidl shared provider; do unzip -q -o "$APP/libs/shizuku-$a.jar" -x 'META-INF/*'; done && jar cf "$B/classes.jar" .)
# SDK 33 自带的 d8 3.3 处理 Shizuku 的 class 会 NPE，优先用 app/vendor/r8/r8.jar 里的新版 D8（见 README）
if [ -f "$APP/vendor/r8/r8.jar" ]; then java -cp "$APP/vendor/r8/r8.jar" com.android.tools.r8.D8 --release --min-api 30 --lib "$PLAT" --output "$B/dex" "$B/classes.jar"
else d8 --release --min-api 30 --lib "$PLAT" --output "$B/dex" "$B/classes.jar"; fi
# --- assemble ---
(cd "$B/apk" && zip -q -r -0 "$B/base.apk" assets lib)
(cd "$B/dex" && zip -q -j "$B/base.apk" classes.dex)
zipalign -f -p 4 "$B/base.apk" "$B/aligned.apk"
# --- sign (首次自动生成专用密钥，之后复用，保证可覆盖安装) ---
KS="$APP/keystore/stepxkit.jks"; [ -f "$KS" ] || keytool -genkeypair -keystore "$KS" -storepass stepxkit2026 -keypass stepxkit2026 -alias stepxkit -keyalg RSA -keysize 2048 -validity 36500 -dname "CN=StepX Kit, O=stepx-pz261a-toolkit" >/dev/null 2>&1
OUT="$ROOT/dist/StepXKit.apk"
apksigner sign --ks "$KS" --ks-pass pass:stepxkit2026 --key-pass pass:stepxkit2026 --out "$OUT" "$B/aligned.apk"
apksigner verify "$OUT" && ls -la "$OUT"
echo "APK -> $OUT"
