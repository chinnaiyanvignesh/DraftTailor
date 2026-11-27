#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="DraftTailor"
BUNDLE_ID="com.drafttailor.app"
VERSION="${VERSION:-1.0.0}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"
ARCH_FLAGS="${BUILD_ARCHS:---arch arm64}"
SIGN_ID="${SIGN_ID:--}"
NOTARY_PROFILE="${NOTARY_PROFILE:-}"
SCRATCH_ARGS=()
if [[ -n "${SCRATCH_PATH:-}" ]]; then
  SCRATCH_ARGS+=(--scratch-path "$SCRATCH_PATH" --disable-sandbox)
fi

DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
DMG_PATH="$DIST_DIR/$APP_NAME-$VERSION.dmg"
DMG_STAGING="$DIST_DIR/dmg-staging"

echo "==> Building $APP_NAME ($VERSION)..."
cd "$ROOT_DIR"
swift build -c release $ARCH_FLAGS "${SCRATCH_ARGS[@]}"

BIN_PATH="$(swift build -c release $ARCH_FLAGS "${SCRATCH_ARGS[@]}" --show-bin-path)/$APP_NAME"
if [[ ! -f "$BIN_PATH" ]]; then
  echo "Error: Built executable not found at $BIN_PATH" >&2
  exit 1
fi

rm -rf "$APP_BUNDLE" "$DMG_STAGING" "$DMG_PATH"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
chmod +x "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

echo "==> Generating app icon..."
swift "$ROOT_DIR/scripts/generate_icon.swift" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"

echo "==> Writing Info.plist with NSServices submenu..."
cat > "$APP_BUNDLE/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>DraftTailor</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.drafttailor.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>DraftTailor</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>__VERSION__</string>
    <key>CFBundleVersion</key>
    <string>__BUILD_NUMBER__</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSHumanReadableCopyright</key>
    <string>Copyright © 2026 DraftTailor Contributors. MIT License.</string>
    <key>NSServices</key>
    <array>
        <dict>
            <key>NSMenuItem</key>
            <dict><key>default</key><string>AI Writing Assistant/Rewrite Professionally</string></dict>
            <key>NSMessage</key>
            <string>rewriteProfessionally</string>
            <key>NSPortName</key>
            <string>DraftTailor</string>
            <key>NSSendTypes</key>
            <array><string>public.utf8-plain-text</string><string>NSStringPboardType</string></array>
        </dict>
        <dict>
            <key>NSMenuItem</key>
            <dict><key>default</key><string>AI Writing Assistant/Fix Grammar</string></dict>
            <key>NSMessage</key>
            <string>fixGrammar</string>
            <key>NSPortName</key>
            <string>DraftTailor</string>
            <key>NSSendTypes</key>
            <array><string>public.utf8-plain-text</string><string>NSStringPboardType</string></array>
        </dict>
        <dict>
            <key>NSMenuItem</key>
            <dict><key>default</key><string>AI Writing Assistant/Make More Natural</string></dict>
            <key>NSMessage</key>
            <string>makeMoreNatural</string>
            <key>NSPortName</key>
            <string>DraftTailor</string>
            <key>NSSendTypes</key>
            <array><string>public.utf8-plain-text</string><string>NSStringPboardType</string></array>
        </dict>
        <dict>
            <key>NSMenuItem</key>
            <dict><key>default</key><string>AI Writing Assistant/Make Concise</string></dict>
            <key>NSMessage</key>
            <string>makeConcise</string>
            <key>NSPortName</key>
            <string>DraftTailor</string>
            <key>NSSendTypes</key>
            <array><string>public.utf8-plain-text</string><string>NSStringPboardType</string></array>
        </dict>
        <dict>
            <key>NSMenuItem</key>
            <dict><key>default</key><string>AI Writing Assistant/Make More Polite</string></dict>
            <key>NSMessage</key>
            <string>makeMorePolite</string>
            <key>NSPortName</key>
            <string>DraftTailor</string>
            <key>NSSendTypes</key>
            <array><string>public.utf8-plain-text</string><string>NSStringPboardType</string></array>
        </dict>
        <dict>
            <key>NSMenuItem</key>
            <dict><key>default</key><string>AI Writing Assistant/Make More Direct</string></dict>
            <key>NSMessage</key>
            <string>makeMoreDirect</string>
            <key>NSPortName</key>
            <string>DraftTailor</string>
            <key>NSSendTypes</key>
            <array><string>public.utf8-plain-text</string><string>NSStringPboardType</string></array>
        </dict>
        <dict>
            <key>NSMenuItem</key>
            <dict><key>default</key><string>AI Writing Assistant/Custom Instruction...</string></dict>
            <key>NSMessage</key>
            <string>customInstruction</string>
            <key>NSPortName</key>
            <string>DraftTailor</string>
            <key>NSSendTypes</key>
            <array><string>public.utf8-plain-text</string><string>NSStringPboardType</string></array>
        </dict>
    </array>
</dict>
</plist>
PLIST

sed -i '' "s/__VERSION__/$VERSION/g; s/__BUILD_NUMBER__/$BUILD_NUMBER/g" "$APP_BUNDLE/Contents/Info.plist"

echo "==> Code signing ($SIGN_ID)..."
if [[ "$SIGN_ID" == "-" ]]; then
  codesign --force --deep --sign - -r="designated => identifier \"$BUNDLE_ID\"" "$APP_BUNDLE"
else
  codesign --force --deep --options runtime --timestamp --sign "$SIGN_ID" "$APP_BUNDLE"
fi

codesign --verify --deep --strict "$APP_BUNDLE"

echo "==> Creating DMG..."
mkdir -p "$DMG_STAGING"
cp -R "$APP_BUNDLE" "$DMG_STAGING/"
ln -s /Applications "$DMG_STAGING/Applications"
hdiutil create -volname "$APP_NAME" -srcfolder "$DMG_STAGING" -ov -format UDZO "$DMG_PATH"
rm -rf "$DMG_STAGING"

if [[ "$SIGN_ID" != "-" ]]; then
  codesign --force --sign "$SIGN_ID" "$DMG_PATH"
  if [[ -n "$NOTARY_PROFILE" ]]; then
    echo "==> Notarizing DMG..."
    xcrun notarytool submit "$DMG_PATH" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG_PATH"
  fi
fi

echo "==> Done:"
echo "    App: $APP_BUNDLE"
echo "    DMG: $DMG_PATH"
