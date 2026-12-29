#!/bin/bash
# Build local development binaries; no dependencies are downloaded.
set -euo pipefail
umask 077
cd "$(dirname "$0")"
SDK="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-$HOME/Library/Android/sdk}}"
command -v xcrun >/dev/null || { echo "Install Apple's Command Line Tools."; exit 1; }
for tool in javac jar keytool zip; do command -v "$tool" >/dev/null || { echo "Missing $tool"; exit 1; }; done
PLATFORM=""
for p in "$SDK"/platforms/android-*; do
  [[ -f "$p/android.jar" ]] || continue
  n="${p##*-}"; [[ "$n" =~ ^[0-9]+$ ]] || continue
  [[ "$n" -ge 29 ]] || continue
  if [[ -z "$PLATFORM" || "$n" -gt "${PLATFORM##*-}" ]]; then PLATFORM="$p"; fi
done
[[ -n "$PLATFORM" ]] || { echo "Install Android SDK platform 29 or newer."; exit 1; }
TOOLS=""
for p in "$SDK"/build-tools/*; do
  if [[ -x "$p/aapt2" && -x "$p/d8" && -x "$p/zipalign" && -x "$p/apksigner" ]]; then TOOLS="$p"; fi
done
[[ -n "$TOOLS" ]] || { echo "Android SDK build-tools missing."; exit 1; }
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/classes" "$WORK/dex" CallDockLink.app/Contents/MacOS
xcrun --sdk macosx clang -fobjc-arc -fblocks -Os -mmacosx-version-min=13.0 Source/Mac/Link.m -framework Cocoa -framework Network -framework Security -o CallDockLink.app/Contents/MacOS/CallDockLink
codesign --force --sign - CallDockLink.app
codesign --verify --strict CallDockLink.app
"$TOOLS/aapt2" link --manifest Source/Android/AndroidManifest.xml -I "$PLATFORM/android.jar" --min-sdk-version 28 --target-sdk-version 29 -o "$WORK/base.apk"
javac -encoding UTF-8 -source 8 -target 8 -classpath "$PLATFORM/android.jar" -d "$WORK/classes" Source/Android/*.java
jar cf "$WORK/classes.jar" -C "$WORK/classes" .
"$TOOLS/d8" --min-api 28 --lib "$PLATFORM/android.jar" --output "$WORK/dex" "$WORK/classes.jar"
(cd "$WORK/dex"; zip -q -j "$WORK/base.apk" ./*.dex)
"$TOOLS/zipalign" -f 4 "$WORK/base.apk" "$WORK/aligned.apk"
KEY_DIR="$HOME/Library/Application Support/CallDockLink"
mkdir -p "$KEY_DIR"; chmod 700 "$KEY_DIR"
KEY="$KEY_DIR/local-development.p12"
if [[ ! -f "$KEY" ]]; then
  keytool -genkeypair -storetype PKCS12 -keystore "$KEY" -storepass android -keypass android -alias calldock -keyalg RSA -keysize 2048 -validity 3650 -dname "CN=CallDock Local Development"
fi
"$TOOLS/apksigner" sign --ks "$KEY" --ks-key-alias calldock --ks-pass pass:android --key-pass pass:android --out "$WORK/CallDockLink.apk" "$WORK/aligned.apk"
"$TOOLS/apksigner" verify "$WORK/CallDockLink.apk"
cp "$WORK/CallDockLink.apk" ./CallDockLink.apk
echo "Built locally: CallDockLink.app and CallDockLink.apk. Review START-HERE.txt before installing."
