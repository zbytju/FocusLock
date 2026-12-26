#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
APP_NAME="FocusLock"
VERSION="1.0.0"
BUILD_NUM="10000"
BUILD_CONFIG="release"
INSTALL_APP=false
LAUNCH_APP=false
RUN_TESTS=false
PACKAGE_DIST=false
UNIVERSAL=false

for arg in "$@"; do
    case "$arg" in
        debug|release) BUILD_CONFIG="$arg" ;;
        --install) INSTALL_APP=true ;;
        --launch) LAUNCH_APP=true ;;
        --test) RUN_TESTS=true ;;
        --package) PACKAGE_DIST=true ;;
        --universal) UNIVERSAL=true ;;
        --native) UNIVERSAL=false ;;
        *)
            echo "Unknown argument: $arg" >&2
            exit 1
            ;;
    esac
done

cd "$ROOT_DIR"

if [ ! -f "$ROOT_DIR/Resources/pinyin_lexicon.tsv" ]; then
    echo "==> Generating offline Pinyin lexicon..."
    swift "$ROOT_DIR/scripts/generate-lexicon.swift" "$ROOT_DIR/Resources/pinyin_lexicon.tsv"
fi

if $RUN_TESTS; then
    echo "==> Running FocusLockCoreSelfTest..."
    swift run FocusLockCoreSelfTest
fi

APP_DIR="$ROOT_DIR/dist/${APP_NAME}.app"
CONTENTS="$APP_DIR/Contents"
rm -rf "$APP_DIR"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources"

if $UNIVERSAL; then
    echo "==> Building ${APP_NAME} (${BUILD_CONFIG}, Universal arm64 + x86_64) with SwiftPM..."
    swift build -c "$BUILD_CONFIG" --arch arm64 --arch x86_64 --product "$APP_NAME"
    BIN_PATH="$(swift build -c "$BUILD_CONFIG" --arch arm64 --arch x86_64 --show-bin-path)/${APP_NAME}"
    ARCH_TAG="universal"
else
    echo "==> Building ${APP_NAME} (${BUILD_CONFIG}, native $(uname -m)) with SwiftPM..."
    swift build -c "$BUILD_CONFIG" --product "$APP_NAME"
    BIN_PATH="$(swift build -c "$BUILD_CONFIG" --show-bin-path)/${APP_NAME}"
    ARCH_TAG="$(uname -m)"
fi

cp "$BIN_PATH" "$CONTENTS/MacOS/${APP_NAME}"
chmod +x "$CONTENTS/MacOS/${APP_NAME}"
cp "$ROOT_DIR/Resources/pinyin_lexicon.tsv" "$CONTENTS/Resources/pinyin_lexicon.tsv"

# Generate native macOS AppIcon.icns using Swift + AppKit
ICONSET_DIR="$ROOT_DIR/.build/AppIcon.iconset"
rm -rf "$ICONSET_DIR"
mkdir -p "$ICONSET_DIR"

swift - "$ICONSET_DIR" << 'SWIFT_EOF'
import AppKit
import Foundation

let outDir = CommandLine.arguments[1]
let sizes: [(String, CGFloat)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for (name, px) in sizes {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(px),
        pixelsHigh: Int(px),
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { continue }
    rep.size = NSSize(width: px, height: px)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let rect = NSRect(x: 0, y: 0, width: px, height: px)
    let inset = px * 0.08
    let bgRect = rect.insetBy(dx: inset, dy: inset)
    let radius = px * 0.22
    let bgPath = NSBezierPath(roundedRect: bgRect, xRadius: radius, yRadius: radius)

    let gradient = NSGradient(
        starting: NSColor(calibratedRed: 0.12, green: 0.34, blue: 0.88, alpha: 1.0),
        ending: NSColor(calibratedRed: 0.09, green: 0.66, blue: 0.56, alpha: 1.0)
    )
    gradient?.draw(in: bgPath, angle: -45)

    // Subtle concentric focus ring
    let ringInset = px * 0.19
    let ringPath = NSBezierPath(ovalIn: rect.insetBy(dx: ringInset, dy: ringInset))
    NSColor.white.withAlphaComponent(0.22).setStroke()
    ringPath.lineWidth = max(1, px * 0.022)
    ringPath.stroke()

    // Outer glass stroke
    NSColor.white.withAlphaComponent(0.24).setStroke()
    bgPath.lineWidth = max(1, px * 0.016)
    bgPath.stroke()

    let symbolSize = px * 0.42
    if let sym = NSImage(systemSymbolName: "lock.shield.fill", accessibilityDescription: nil)
        ?? NSImage(systemSymbolName: "lock.fill", accessibilityDescription: nil) {
        let cfg = NSImage.SymbolConfiguration(pointSize: symbolSize, weight: .semibold)
            .applying(.init(paletteColors: [.white]))
        if let styled = sym.withSymbolConfiguration(cfg) {
            let s = styled.size
            let target = px * 0.48
            let scale = target / max(s.width, s.height)
            let w = s.width * scale
            let h = s.height * scale
            let drawRect = NSRect(x: (px - w) / 2, y: (px - h) / 2, width: w, height: h)
            styled.draw(in: drawRect)
        }
    }

    NSGraphicsContext.restoreGraphicsState()

    if let png = rep.representation(using: .png, properties: [:]) {
        try? png.write(to: URL(fileURLWithPath: "\(outDir)/\(name)"))
    }
}
SWIFT_EOF

iconutil -c icns "$ICONSET_DIR" -o "$CONTENTS/Resources/AppIcon.icns"
rm -rf "$ICONSET_DIR"

cat > "$CONTENTS/Info.plist" << PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.focuslock.macos</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUM}</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <false/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST

SIGN_IDENTITY="${SIGN_IDENTITY:-}"
if [ -z "$SIGN_IDENTITY" ]; then
    if $PACKAGE_DIST; then
        SIGN_IDENTITY="-"
    elif security find-identity -p codesigning 2>/dev/null | grep -q '"FocusLock Local Dev"'; then
        SIGN_IDENTITY="FocusLock Local Dev"
    else
        SIGN_IDENTITY="-"
    fi
fi

echo "==> Signing ${APP_DIR} with identity: ${SIGN_IDENTITY}..."
codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_DIR"
lipo -info "$CONTENTS/MacOS/${APP_NAME}"
echo "==> Built: ${APP_DIR}"

if $PACKAGE_DIST; then
    echo "==> Packaging release artifacts..."
    ZIP_NAME="${APP_NAME}-v${VERSION}-macOS-${ARCH_TAG}.zip"
    DMG_NAME="${APP_NAME}-v${VERSION}-macOS-${ARCH_TAG}.dmg"
    STAGE_DIR="$ROOT_DIR/.build/dmg-stage"

    rm -rf "$STAGE_DIR" "$ROOT_DIR/dist/$ZIP_NAME" "$ROOT_DIR/dist/$DMG_NAME" "$ROOT_DIR/dist/SHA256SUMS.txt"
    mkdir -p "$STAGE_DIR"
    ditto "$APP_DIR" "$STAGE_DIR/${APP_NAME}.app"
    ln -s /Applications "$STAGE_DIR/Applications"

    ditto -c -k --norsrc --keepParent "$APP_DIR" "$ROOT_DIR/dist/$ZIP_NAME"
    hdiutil create \
        -volname "${APP_NAME} v${VERSION}" \
        -srcfolder "$STAGE_DIR" \
        -ov -format UDZO \
        "$ROOT_DIR/dist/$DMG_NAME" >/dev/null
    rm -rf "$STAGE_DIR"

    (cd "$ROOT_DIR/dist" && shasum -a 256 "$DMG_NAME" "$ZIP_NAME" > SHA256SUMS.txt)
    echo "==> Packaged:"
    ls -lh "$ROOT_DIR/dist/$DMG_NAME" "$ROOT_DIR/dist/$ZIP_NAME" "$ROOT_DIR/dist/SHA256SUMS.txt"
    cat "$ROOT_DIR/dist/SHA256SUMS.txt"
fi

if $INSTALL_APP; then
    echo "==> Installing to /Applications/${APP_NAME}.app..."
    pkill -x "$APP_NAME" 2>/dev/null || true
    rm -rf "/Applications/${APP_NAME}.app"
    ditto "$APP_DIR" "/Applications/${APP_NAME}.app"
    LOCAL_SIGN="$SIGN_IDENTITY"
    if security find-identity -p codesigning 2>/dev/null | grep -q '"FocusLock Local Dev"'; then
        LOCAL_SIGN="FocusLock Local Dev"
    fi
    codesign --force --deep --sign "$LOCAL_SIGN" "/Applications/${APP_NAME}.app"
    echo "==> Installed: /Applications/${APP_NAME}.app"
fi

if $LAUNCH_APP; then
    if $INSTALL_APP; then
        open "/Applications/${APP_NAME}.app"
    else
        open "$APP_DIR"
    fi
fi
