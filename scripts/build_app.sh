#!/bin/bash
# Builds TuckBar.app (a native menu bar app) and packages a distributable zip.
set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME="TuckBar"
VERSION="1.7.2"
BUILD_DIR="build"
DIST_DIR="dist"
APP="$DIST_DIR/$APP_NAME.app"

mkdir -p "$BUILD_DIR" "$DIST_DIR"

echo "==> Compiling Swift sources"
swiftc -O \
  -framework AppKit -framework Carbon -framework ApplicationServices -framework ServiceManagement \
  Sources/TuckBar/*.swift -o "$BUILD_DIR/$APP_NAME"

echo "==> Rendering app icon"
if [ ! -f "$BUILD_DIR/icon-1024.png" ]; then
  swift scripts/make_icon.swift "$BUILD_DIR/icon-1024.png"
fi

echo "==> Building AppIcon.icns"
ICONSET="$BUILD_DIR/AppIcon.iconset"
rm -rf "$ICONSET"
mkdir -p "$ICONSET"
for sz in 16 32 128 256 512; do
  sips -z "$sz" "$sz" "$BUILD_DIR/icon-1024.png" --out "$ICONSET/icon_${sz}x${sz}.png" >/dev/null
  sips -z $((sz*2)) $((sz*2)) "$BUILD_DIR/icon-1024.png" --out "$ICONSET/icon_${sz}x${sz}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$BUILD_DIR/AppIcon.icns"

echo "==> Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BUILD_DIR/$APP_NAME" "$APP/Contents/MacOS/$APP_NAME"
chmod +x "$APP/Contents/MacOS/$APP_NAME"
cp "$BUILD_DIR/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
sips -z 128 128 "$BUILD_DIR/icon-1024.png" --out "$APP/Contents/Resources/AppIconSmall.png" >/dev/null

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>TuckBar</string>
    <key>CFBundleDisplayName</key><string>TuckBar</string>
    <key>CFBundleIdentifier</key><string>com.tuckbar.app</string>
    <key>CFBundleExecutable</key><string>TuckBar</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleDevelopmentRegion</key><string>zh_CN</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSHumanReadableCopyright</key><string>TuckBar — built with Swift &amp; AppKit</string>
</dict>
</plist>
PLIST

echo "==> Ad-hoc signing"
codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true

echo "==> Zipping"
rm -f "$DIST_DIR/TuckBar-v${VERSION}.zip"
( cd "$DIST_DIR" && COPYFILE_DISABLE=1 ditto -c -k --norsrc --keepParent "$APP_NAME.app" "TuckBar-v${VERSION}.zip" )

echo "==> Building DMG (preserves executable permissions)"
DMG_ROOT="$BUILD_DIR/dmg-root"
rm -rf "$DMG_ROOT"
mkdir -p "$DMG_ROOT"
cp -R "$APP" "$DMG_ROOT/$APP_NAME.app"
ln -s /Applications "$DMG_ROOT/Applications"
DMG="$DIST_DIR/TuckBar-v${VERSION}.dmg"
rm -f "$DMG"
hdiutil create -volname "TuckBar" -srcfolder "$DMG_ROOT" -ov -format UDZO "$DMG" >/dev/null

echo "==> Building installer package (.pkg)"
PKG_ROOT="$BUILD_DIR/pkg-root"
rm -rf "$PKG_ROOT"
mkdir -p "$PKG_ROOT"
cp -R "$APP" "$PKG_ROOT/$APP_NAME.app"
chmod +x "$PKG_ROOT/$APP_NAME.app/Contents/MacOS/$APP_NAME"
PKG_SCRIPTS="$BUILD_DIR/pkg-scripts"
rm -rf "$PKG_SCRIPTS"
mkdir -p "$PKG_SCRIPTS"
cp scripts/installer/postinstall "$PKG_SCRIPTS/postinstall"
chmod +x "$PKG_SCRIPTS/postinstall"
COMPONENT_PKG="$BUILD_DIR/TuckBar-component.pkg"
rm -f "$COMPONENT_PKG"
pkgbuild --root "$PKG_ROOT" \
  --identifier "com.tuckbar.app" \
  --version "$VERSION" \
  --install-location "/Applications" \
  --scripts "$PKG_SCRIPTS" \
  "$COMPONENT_PKG" >/dev/null
PKG_STAGE="$BUILD_DIR/pkg-stage"
rm -rf "$PKG_STAGE"
mkdir -p "$PKG_STAGE"
cp "$COMPONENT_PKG" "$PKG_STAGE/TuckBar-component.pkg"
PKG_RES="$BUILD_DIR/pkg-resources"
rm -rf "$PKG_RES"
mkdir -p "$PKG_RES"
cp scripts/installer/welcome.html scripts/installer/readme.html scripts/installer/conclusion.html "$PKG_RES/"
INSTALLER="$DIST_DIR/TuckBar-v${VERSION}-installer.pkg"
rm -f "$INSTALLER"
productbuild --distribution scripts/installer/Distribution.xml \
  --resources "$PKG_RES" \
  --package-path "$PKG_STAGE" \
  "$INSTALLER" >/dev/null

echo "==> Source archive"
rm -f "$DIST_DIR/TuckBar-v${VERSION}-source.zip"
zip -qr -X "$DIST_DIR/TuckBar-v${VERSION}-source.zip" Sources scripts Package.swift README.md -x "*.DS_Store"

echo "Done: $APP"
echo "Zip : $DIST_DIR/TuckBar-v${VERSION}.zip"
echo "DMG : $DIST_DIR/TuckBar-v${VERSION}.dmg"
echo "PKG : $INSTALLER"