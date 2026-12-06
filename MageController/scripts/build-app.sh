#!/bin/bash
# 构建 MAGE Controller.app（菜单栏 App + mage-helper 拦截守护进程）
set -e
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
APP="$ROOT/dist/MAGE Controller.app"
BUILD=.build/release
HELPER="$APP/Contents/MacOS/mage-helper"
UPDATER="$APP/Contents/MacOS/mage-updater"
VERSION="${MAGE_VERSION:-0.1.10}"
BUILD_NUMBER="${MAGE_BUILD_NUMBER:-1}"
REVISION="${MAGE_SOURCE_REVISION:-$(git rev-parse HEAD 2>/dev/null || echo unknown)}"
KEYCHAIN="$HOME/Library/Keychains/mage-dev.keychain-db"
SIGN_IDENTITY="MAGE Dev Signing"

[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "无效版本号: $VERSION" >&2; exit 2; }
[[ "$BUILD_NUMBER" =~ ^[0-9]+$ ]] || { echo "无效构建号" >&2; exit 2; }
[[ "$REVISION" == unknown || "$REVISION" =~ ^[0-9a-f]{40}$ ]] || { echo "无效源码提交号" >&2; exit 2; }

if [ "${MAGE_ADHOC_SIGN:-0}" != "1" ]; then
  if [ -n "${MAGE_SIGNING_KEYCHAIN_PASSWORD:-}" ]; then
    security unlock-keychain -p "$MAGE_SIGNING_KEYCHAIN_PASSWORD" "$KEYCHAIN"
  fi
  if ! security find-identity -v -p codesigning "$KEYCHAIN" 2>/dev/null | grep -Fq "$SIGN_IDENTITY"; then
    echo "找不到 $SIGN_IDENTITY。请检查 mage-dev 专用钥匙串。临时签名须显式设置 MAGE_ADHOC_SIGN=1。" >&2
    exit 1
  fi
fi

swift build -c release

rm -rf "$ROOT/dist"
mkdir -p "$APP/Contents/MacOS"

cp "$BUILD/MageControllerApp" "$APP/Contents/MacOS/MAGE Controller"
cp "$BUILD/mage-helper"       "$HELPER"
cp "$BUILD/mage-updater"      "$UPDATER"
mkdir -p "$APP/Contents/Resources"
cp "$ROOT/AppIcon.icns"       "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key>
    <string>com.fiio.mage-controller</string>
    <key>CFBundleName</key>
    <string>MAGE Controller</string>
    <key>CFBundleDisplayName</key>
    <string>MAGE Controller</string>
    <key>CFBundleVersion</key>
    <string>$BUILD_NUMBER</string>
    <key>CFBundleShortVersionString</key>
    <string>$VERSION</string>
    <key>MAGESourceRevision</key>
    <string>$REVISION</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleExecutable</key>
    <string>MAGE Controller</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
EOF

test -x "$HELPER" || { echo "helper 缺失或不可执行: $HELPER" >&2; exit 1; }

# 固定身份签名（MAGE Dev Signing 自签名证书）：adhoc 每次构建哈希都变，
# macOS 会当成新应用反复弹权限框；固定证书后辅助功能/输入监控授权跨构建保留。
if [ "${MAGE_ADHOC_SIGN:-0}" != "1" ]; then
  codesign --force --sign "$SIGN_IDENTITY" --keychain "$KEYCHAIN" "$HELPER"
  codesign --force --sign "$SIGN_IDENTITY" --keychain "$KEYCHAIN" "$UPDATER"
  codesign --force --sign "$SIGN_IDENTITY" --keychain "$KEYCHAIN" "$APP"
else
  echo "使用 adhoc 签名（重新构建后系统权限可能需要重新授予）" >&2
  codesign --force --sign - "$HELPER"
  codesign --force --sign - "$UPDATER"
  codesign --force --sign - "$APP"
fi
codesign --verify --deep --strict --verbose=2 "$APP"
codesign --verify --strict --verbose=2 "$HELPER"
codesign --verify --strict --verbose=2 "$UPDATER"
echo "已生成: $APP"
echo "helper: $HELPER"
