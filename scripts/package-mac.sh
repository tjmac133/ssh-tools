#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$ROOT/dist"
APP_NAME="SSHTools"
APP_BUNDLE="$DIST_DIR/${APP_NAME}.app"
DMG_PATH="$DIST_DIR/${APP_NAME}.dmg"
VERSION="${MARKETING_VERSION:-0.1.0}"
BUILD_NUMBER="${CURRENT_PROJECT_VERSION:-1}"
BUNDLE_ID="com.shtools.ssh-tools"
BIN_PATH="$ROOT/.build/release/${APP_NAME}"

if [[ ! -x "$BIN_PATH" ]]; then
  echo "未找到 Release 二进制：$BIN_PATH，请先运行 swift build -c release" >&2
  exit 1
fi

rm -rf "$APP_BUNDLE" "$DMG_PATH"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
chmod +x "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

if [[ -f "$ROOT/SSHTools/AppIcon.icns" ]]; then
  cp "$ROOT/SSHTools/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
fi

# 将 Info.plist 中的 Xcode 变量替换为实际值
sed \
  -e "s|\$(EXECUTABLE_NAME)|$APP_NAME|g" \
  -e "s|\$(PRODUCT_BUNDLE_IDENTIFIER)|$BUNDLE_ID|g" \
  -e "s|\$(PRODUCT_NAME)|$APP_NAME|g" \
  -e "s|\$(MARKETING_VERSION)|$VERSION|g" \
  -e "s|\$(CURRENT_PROJECT_VERSION)|$BUILD_NUMBER|g" \
  -e "s|\$(MACOSX_DEPLOYMENT_TARGET)|15.0|g" \
  "$ROOT/SSHTools/Info.plist" > "$APP_BUNDLE/Contents/Info.plist"

printf 'APPL????' > "$APP_BUNDLE/Contents/PkgInfo"

# 使用本地 ad-hoc 签名并附加 entitlements
codesign --force --deep --sign - \
  --entitlements "$ROOT/SSHTools/SSHTools.entitlements" \
  "$APP_BUNDLE"

# 打包为可分发 DMG（包含 Applications 快捷方式）
STAGE_DIR="$(mktemp -d)"
trap 'rm -rf "$STAGE_DIR"' EXIT
cp -R "$APP_BUNDLE" "$STAGE_DIR/"
ln -s /Applications "$STAGE_DIR/Applications"

hdiutil create \
  -volname "SSH Tools" \
  -srcfolder "$STAGE_DIR" \
  -ov \
  -format UDZO \
  "$DMG_PATH"

echo "打包完成："
echo "  App: $APP_BUNDLE"
echo "  DMG: $DMG_PATH"
