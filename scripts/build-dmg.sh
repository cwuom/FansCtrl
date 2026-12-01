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
VOLNAME="MacSteward ${VERSION}"
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/macsteward-dmg.XXXXXX")"
RW="$STAGE.rw.dmg"
MOUNT=""
cleanup() {
    [ -n "$MOUNT" ] && hdiutil detach "$MOUNT" -quiet -force 2>/dev/null || true
    rm -rf "$STAGE" "$RW"
}
trap cleanup EXIT

cp -R build/MacSteward.app "$STAGE/"
ln -s /Applications "$STAGE/Applications"
# 背景图由 scripts/make-dmg-background.swift 生成并提交在 Support/ 中；放进隐藏目录，访达窗口里看不到
mkdir "$STAGE/.background"
cp Support/dmg-background.tiff "$STAGE/.background/background.tiff"
chflags hidden "$STAGE/.background"

# 先做一个可写镜像，挂载后让访达排好窗口布局（写进卷里的 .DS_Store），最后再压缩成只读
rm -f "$DMG" "$RW"
hdiutil create -volname "$VOLNAME" -srcfolder "$STAGE" -fs HFS+ -format UDRW -ov "$RW" -quiet
# 同名卷已挂载时（比如上次打包没卸载干净）先卸载，否则新卷会挂到 “... 1” 下面
[ -d "/Volumes/$VOLNAME" ] && hdiutil detach "/Volumes/$VOLNAME" -quiet -force || true
MOUNT="$(hdiutil attach "$RW" -readwrite -noverify -noautoopen -nobrowse | awk -F'\t' '/\/Volumes\// {print $NF}' | tail -1)"

# 数值和 make-dmg-background.swift 保持一致：窗口内容 640×400，图标 128，中心在 (170,196) 和 (470,196)
# 访达偶尔不记住第一次设的窗口大小，所以关掉重开后再设一次；最后等它把布局写进 .DS_Store 再卸载
if ! osascript <<APPLESCRIPT
tell application "Finder"
    tell disk "$VOLNAME"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        try
            set pathbar visible of container window to false
        end try
        set the bounds of container window to {200, 120, 840, 548}
        set opts to the icon view options of container window
        set arrangement of opts to not arranged
        set icon size of opts to 128
        set text size of opts to 13
        set background picture of opts to file ".background:background.tiff"
        set position of item "MacSteward.app" of container window to {170, 196}
        set position of item "Applications" of container window to {470, 196}
        -- 开着“显示隐藏文件”的用户也能看到 .background，把它挪到可视区域之外
        try
            set position of item ".background" of container window to {900, 900}
        end try
        close
        open
        delay 1
        set the bounds of container window to {200, 120, 840, 548}
        update without registering applications
        delay 2
        close
    end tell
end tell
APPLESCRIPT
then
    echo "警告：访达没能设置窗口布局（可能缺少自动化权限），DMG 仍可用，只是没有背景和图标位置" >&2
fi
for _ in $(seq 1 20); do
    [ -f "$MOUNT/.DS_Store" ] && break
    sleep 0.5
done
sleep 2
chmod -Rf go-w "$MOUNT" 2>/dev/null || true
sync
hdiutil detach "$MOUNT" -quiet
MOUNT=""

# diskutil image 没有转换子命令，压缩只读镜像仍用 hdiutil convert
hdiutil convert "$RW" -format UDZO -imagekey zlib-level=9 -o "$DMG" -quiet
codesign --force --sign - "$DMG"
hdiutil verify "$DMG" >/dev/null

echo "已生成 $DMG"
