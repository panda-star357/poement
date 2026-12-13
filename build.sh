#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="Poement.app"
BUILD_DIR="$ROOT/build"
APP_DIR="$BUILD_DIR/$APP_NAME"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RES_DIR="$CONTENTS_DIR/Resources"
DEFAULT_LIB_DIR="$RES_DIR/DefaultLibrary"
ICONSET_DIR="$BUILD_DIR/AppIcon.iconset"

UNIVERSAL=0
INSTALL_APP=0
MAKE_ZIP=0
MIN_MACOS="${MIN_MACOS:-14.0}"

for arg in "$@"; do
    case "$arg" in
        --universal) UNIVERSAL=1 ;;
        --install) INSTALL_APP=1 ;;
        --zip) MAKE_ZIP=1 ;;
        -h|--help)
            cat <<'USAGE'
Usage: ./build.sh [options]

Options:
  --universal   Build a universal (arm64 + x86_64) macOS binary
  --install     Copy the built Poement.app into /Applications
  --zip         Create a distributable zip archive in build/
  -h, --help    Show this help message
USAGE
            exit 0
            ;;
        *)
            echo "Unknown option: $arg" >&2
            exit 1
            ;;
    esac
done

rm -rf "$APP_DIR" "$ICONSET_DIR"
mkdir -p "$MACOS_DIR" "$RES_DIR" "$DEFAULT_LIB_DIR" "$ICONSET_DIR"

echo "Generating AppIcon..."
swift - "$ICONSET_DIR" <<'EOF'
import AppKit
import Foundation

let outDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let sizes: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

for (filename, px) in sizes {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    rep.size = NSSize(width: s, height: s)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let outer = NSRect(x: s * 0.08, y: s * 0.08, width: s * 0.84, height: s * 0.84)
    let bgPath = NSBezierPath(roundedRect: outer, xRadius: s * 0.19, yRadius: s * 0.19)
    let bgGrad = NSGradient(
        starting: NSColor(srgbRed: 0.13, green: 0.14, blue: 0.17, alpha: 1.0),
        ending: NSColor(srgbRed: 0.08, green: 0.09, blue: 0.11, alpha: 1.0)
    )!
    bgGrad.draw(in: bgPath, angle: -90)

    NSColor(white: 1.0, alpha: 0.12).setStroke()
    bgPath.lineWidth = max(1.0, s * 0.012)
    bgPath.stroke()

    let sealRect = NSRect(x: s * 0.25, y: s * 0.25, width: s * 0.50, height: s * 0.50)
    let sealPath = NSBezierPath(roundedRect: sealRect, xRadius: s * 0.08, yRadius: s * 0.08)
    NSColor(srgbRed: 0.722, green: 0.231, blue: 0.165, alpha: 1.0).setFill()
    sealPath.fill()

    let innerSeal = sealRect.insetBy(dx: s * 0.035, dy: s * 0.035)
    let innerPath = NSBezierPath(roundedRect: innerSeal, xRadius: s * 0.055, yRadius: s * 0.055)
    NSColor(white: 1.0, alpha: 0.35).setStroke()
    innerPath.lineWidth = max(0.75, s * 0.01)
    innerPath.stroke()

    let fontSize = s * 0.31
    let font = NSFont(name: "STSongti-SC-Bold", size: fontSize)
        ?? NSFont(name: "Songti SC", size: fontSize)
        ?? NSFont.systemFont(ofSize: fontSize, weight: .bold)
    let attr = NSAttributedString(string: "诗", attributes: [
        .font: font,
        .foregroundColor: NSColor(srgbRed: 1.0, green: 0.985, blue: 0.96, alpha: 0.96)
    ])
    let textSize = attr.size()
    let textOrigin = NSPoint(
        x: (s - textSize.width) * 0.5,
        y: (s - textSize.height) * 0.5 - s * 0.01
    )
    attr.draw(at: textOrigin)

    NSGraphicsContext.restoreGraphicsState()
    let pngData = rep.representation(using: .png, properties: [:])!
    try pngData.write(to: outDir.appendingPathComponent(filename))
}
EOF

iconutil -c icns "$ICONSET_DIR" -o "$RES_DIR/AppIcon.icns"
rm -rf "$ICONSET_DIR"

compile_arch() {
    local arch="$1"
    local out="$2"
    echo "Compiling Swift sources ($arch-apple-macosx$MIN_MACOS)..."
    swiftc -O -swift-version 5 \
        -target "${arch}-apple-macosx${MIN_MACOS}" \
        -framework AppKit -framework QuartzCore \
        "$ROOT"/Sources/*.swift \
        -o "$out"
}

if [[ "$UNIVERSAL" -eq 1 ]]; then
    compile_arch arm64 "$BUILD_DIR/Poement-arm64"
    compile_arch x86_64 "$BUILD_DIR/Poement-x86_64"
    lipo -create -output "$MACOS_DIR/Poement" \
        "$BUILD_DIR/Poement-arm64" \
        "$BUILD_DIR/Poement-x86_64"
    rm -f "$BUILD_DIR/Poement-arm64" "$BUILD_DIR/Poement-x86_64"
    ARCH_LABEL="universal"
else
    HOST_ARCH="$(uname -m)"
    compile_arch "$HOST_ARCH" "$MACOS_DIR/Poement"
    ARCH_LABEL="$HOST_ARCH"
fi

cp "$ROOT/Resources/Info.plist" "$CONTENTS_DIR/Info.plist"

cp -R "$ROOT"/Resources/*.lproj "$RES_DIR/"

if [[ -f "$ROOT/data/public-poems.json" ]]; then
    cp "$ROOT/data/public-poems.json" "$DEFAULT_LIB_DIR/public-poems.json"
fi
if [[ -f "$ROOT/THIRD-PARTY-NOTICES.txt" ]]; then
    cp "$ROOT/THIRD-PARTY-NOTICES.txt" "$DEFAULT_LIB_DIR/THIRD-PARTY-NOTICES.txt"
fi

echo "Signing bundle (ad-hoc)..."
codesign --force --deep --sign - "$APP_DIR"

echo "Built: $APP_DIR"

if [[ "$MAKE_ZIP" -eq 1 ]]; then
    ZIP_PATH="$BUILD_DIR/Poement-macos-${ARCH_LABEL}.zip"
    rm -f "$ZIP_PATH"
    ditto -c -k --sequesterRsrc --keepParent "$APP_DIR" "$ZIP_PATH"
    echo "Packaged: $ZIP_PATH"
fi

if [[ "$INSTALL_APP" -eq 1 ]]; then
    echo "Installing to /Applications/$APP_NAME..."
    rm -rf "/Applications/$APP_NAME"
    cp -R "$APP_DIR" "/Applications/$APP_NAME"
    echo "Installed: /Applications/$APP_NAME"
fi
