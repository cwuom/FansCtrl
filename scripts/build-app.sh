#!/bin/bash
# 构建 release 版本并组装 build/MacSteward.app。
# 签名：设置了 MACSTEWARD_SIGN_IDENTITY，或钥匙串里有 scripts/make-signing-identity.sh 创建的
# “MacSteward Local Signing” 证书时用它签名；否则 ad-hoc 签名。
# ad-hoc 签名的每个版本代码哈希都不同，系统会把辅助功能等授权当成新 App，升级后要重新授权；
# 用固定证书签名后系统按证书识别，升级不丢授权。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Support/Info.plist)"
if ! grep -q "version = \"$VERSION\"" Sources/FanCore/BuildInfo.swift; then
    echo "版本不一致：Info.plist 为 $VERSION，请同步 Sources/FanCore/BuildInfo.swift" >&2
    exit 1
fi

SIGN_ID="${MACSTEWARD_SIGN_IDENTITY:-}"
if [ -z "$SIGN_ID" ] && security find-certificate -c "MacSteward Local Signing" >/dev/null 2>&1; then
    SIGN_ID="MacSteward Local Signing"
fi
SIGN_ID="${SIGN_ID:--}"
[ "$SIGN_ID" = "-" ] && echo "签名：ad-hoc" || echo "签名：$SIGN_ID"

swift build -c release
BIN="$(swift build -c release --show-bin-path)"

APP="$ROOT/build/MacSteward.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp Support/Info.plist "$APP/Contents/Info.plist"
cp "$BIN/MacStewardApp" "$APP/Contents/MacOS/MacSteward"
cp "$BIN/stewardd" "$BIN/steward" "$APP/Contents/MacOS/"
cp Support/install.sh Support/uninstall.sh Support/AppIcon.icns "$APP/Contents/Resources/"
# 界面文案：源码里的中文就是 key，英文译文在 en.lproj
cp -R Support/en.lproj Support/zh-Hans.lproj "$APP/Contents/Resources/"
chmod 755 "$APP/Contents/Resources/"*.sh
# 图标由 scripts/make-icon.swift 生成并提交在 Support/ 中，构建时无需重新绘制

# 访达右键扩展：SwiftPM 只产出可执行文件，这里组装成 .appex，版本号跟随主程序
APPEX="$APP/Contents/PlugIns/MacStewardFinder.appex"
mkdir -p "$APPEX/Contents/MacOS" "$APPEX/Contents/Resources"
cp "$BIN/MacStewardFinder" "$APPEX/Contents/MacOS/MacStewardFinder"
cp Support/FinderExtension-Info.plist "$APPEX/Contents/Info.plist"
BUILD_NUMBER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' Support/Info.plist)"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APPEX/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$APPEX/Contents/Info.plist"
# 扩展在还没收到主程序设置时用自己的文案
cp -R Support/en.lproj Support/zh-Hans.lproj "$APPEX/Contents/Resources/"

# 先签内部可执行文件和扩展，再签外层 App
for exe in stewardd steward; do
    codesign --force --options runtime --sign "$SIGN_ID" "$APP/Contents/MacOS/$exe"
done
codesign --force --options runtime --entitlements Support/FinderExtension.entitlements --sign "$SIGN_ID" "$APPEX"
# 强化运行时下向访达发送 Apple 事件需要显式授权
codesign --force --options runtime --entitlements Support/MacSteward.entitlements --sign "$SIGN_ID" "$APP/Contents/MacOS/MacSteward"
codesign --force --options runtime --entitlements Support/MacSteward.entitlements --sign "$SIGN_ID" "$APP"
codesign --verify --strict "$APP"

echo "已生成 $APP"
