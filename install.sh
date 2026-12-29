#!/bin/bash
# Run with bash. No sudo, background login items, telemetry or downloads.
set -euo pipefail
umask 077
cd "$(dirname "$0")"
export PATH="/opt/homebrew/bin:/usr/local/bin:/opt/local/bin:$HOME/Library/Android/sdk/platform-tools:$HOME/platform-tools:$HOME/Android/Sdk/platform-tools:$HOME/.local/bin:$PATH"
mode="${1:-install}"
data="$HOME/Library/Application Support/CallDockLink"
target="$HOME/Applications/CallDockLink.app"
fail(){ printf '%s\n' "$*" >&2;exit 1; }
if [ "$mode" = build ];then
    mkdir -p "$HOME/Applications"
    xcrun --find clang >/dev/null || fail "Apple Command Line Tools are needed only to build from source."
    localdir=$(mktemp -d "$HOME/Applications/CallDockBuild.XXXXXX")
    app="$localdir/CallDockLink.app"
    mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
    cp CallDockLink.app/Contents/Info.plist "$app/Contents/"
    cp CallDockLink.app/Contents/Resources/CallDockLink.icns "$app/Contents/Resources/"
    xcrun --sdk macosx clang -fobjc-arc -fblocks -Os -mmacosx-version-min=13.0 Source/Mac/Link.m -framework Cocoa -framework Network -framework Security -o "$app/Contents/MacOS/CallDockLink"
    codesign --force --sign - "$app"
    codesign --verify --strict "$app"
    printf 'Built %s\n' "$app"
    open "$app"
    exit 0
fi
if [ "$mode" = preview ];then open CallDockLink.app; exit 0; fi
if [ "$mode" != install ] && [ "$mode" != usb ] && [ "$mode" != pair ];then fail "Use bash install.sh [preview|pair|usb|build]";fi
command -v adb >/dev/null || fail "ADB missing. Put Google Android platform-tools in ~/platform-tools and retry."
if [ "$(adb -d get-state 2>/dev/null || true)" != device ];then
    fail "Connect one Android by USB data cable. Turn on USB debugging and approve this Mac, then retry."
fi
mkdir -p "$HOME/Applications" "$data"
[ ! -L "$data" ] || fail "Use a regular app data folder."
chmod 700 "$data"
if [ ! -e "$target" ];then
    ditto CallDockLink.app "$target"
elif ! cmp -s CallDockLink.app/Contents/MacOS/CallDockLink "$target/Contents/MacOS/CallDockLink"; then
    fail "An existing different CallDockLink.app is in ~/Applications. Move it aside first."
fi
if [ "$mode" = install ];then
    echo "Installing CallDock Link on the connected Android. Approve installation on your phone if prompted."
    adb -d install -r CallDockLink.apk
fi
port=""; temp=""
cleanup(){
    if [ -n "$port" ];then adb -d forward --remove "tcp:$port" >/dev/null 2>&1 || true;fi
    if [ -n "$temp" ];then rm -f "$temp";fi
}
trap cleanup EXIT
sysport(){ case "$1" in ''|*[!0-9]*) return 1;; esac; [ "$1" -ge 1024 ] && [ "$1" -le 65535 ]; }
if [ ! -f "$data/pair" ] || [ "$mode" = pair ] || { [ "$mode" = install ] && [ ! -f "$data/v21" ]; };then
    if [ "$mode" = usb ];then fail "Pair first by running bash install.sh";fi
    key=$(openssl rand -hex 12)
    echo "On your unlocked phone, match code ${key:0:8} and tap Link & start. Allow phone access."
    if [ "$mode" = pair ];then echo "If already linked, tap Unlink Mac first. Then tap Link & start.";fi
    adb -d shell am start -n local.calldock.link/.Home --es setup "$key" >/dev/null
    port=$(adb -d forward tcp:0 "localabstract:calldock_$key" | tr -d '\r\n')
    sysport "$port" || fail "USB forwarding failed. Update Android platform-tools and retry."
    pair=""
    for ((i=0;i<120;i++)); do
        pair=$(printf 'GET %s\n' "$key" | nc -w 3 127.0.0.1 "$port" 2>/dev/null || true)
        if [[ $pair =~ ^CD2\ [0-9a-f]{64}\ [0-9a-f]{64}(\ [0-9a-fA-F.:\ ]*)?$ ]];then break;fi
        pair="";sleep 1
    done
    [ -n "$pair" ] || fail "No USB confirmation. Leave the phone unlocked and run bash install.sh pair."
    adb -d forward --remove "tcp:$port" >/dev/null || true;port=""
    # A fresh pairing supersedes saved addresses for the previous phone.
    if [ -f "$data/networks" ] || [ -f "$data/address" ];then
        prior=$(mktemp -d "$data/previous.XXXXXX")
        for f in networks address; do
            if [ -f "$data/$f" ];then mv "$data/$f" "$prior/";fi
        done
    fi
    echo "USB pairing complete."
else
    echo "Using your existing pairing. Tap Start link on Android if it is stopped."
    adb -d shell am start -n local.calldock.link/.Home >/dev/null
    pair=$(sed 's/ usb=[0-9]*$//' "$data/pair")
fi
# Local transport only. Never turns on wireless debugging or exposes the ADB port.
usb=$(adb -d forward tcp:0 tcp:47681 2>/dev/null|tr -d '\r\n' || true)
if sysport "$usb";then pair="$pair usb=$usb"; fi
temp=$(mktemp "$data/paired.XXXXXX")
printf '%s\n' "$pair" >"$temp"
chmod 600 "$temp";mv "$temp" "$data/pair";temp=""
touch "$data/v21"
echo "Open CallDock Link. If it was already open, click Reconnect. You may unplug after pairing."
echo "Voice stays on the phone. Use your phone headset for private calls."
open "$target" || fail "The Mac app is not notarized. See START-HERE.txt for the local build option."
