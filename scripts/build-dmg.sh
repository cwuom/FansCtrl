#!/bin/bash
# 构建 App 并打包成 build/MacSteward-<版本>.dmg（含 Applications 快捷方式，拖拽安装）。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

# 发布前确认英文译文齐全，缺了会在英文界面里露出中文
python3 scripts/check-l10n.py
./scripts/build-app.sh

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Support/Info.plist)"
DMG="$ROOT/build/MacSteward-${VERSION}.dmg"
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/macsteward-dmg.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT

cp -R build/MacSteward.app "$STAGE/"
ln -s /Applications "$STAGE/Applications"

rm -f "$DMG"
# macOS 27 起 hdiutil create 已弃用，优先用 diskutil image；旧系统没有该子命令时再回退
if diskutil image create from --help >/dev/null 2>&1; then
    diskutil image create from --format UDZO --volumeName "MacSteward ${VERSION}" "$STAGE" "$DMG" >/dev/null
else
    hdiutil create -volname "MacSteward ${VERSION}" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null
fi
codesign --force --sign - "$DMG"
hdiutil verify "$DMG" >/dev/null

echo "已生成 $DMG"
