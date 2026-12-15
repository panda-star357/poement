#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"

APP_NAME="Poement.app"
BUILD_DIR="$ROOT/build"
TEST_BUILD=0
UNIVERSAL=0
INSTALL_APP=0
MAKE_ZIP=0
MAKE_PKG=0
MAKE_DMG=0
MIN_MACOS="${MIN_MACOS:-14.0}"
COMPILE_FLAGS=()

# The manifest is part of the shipped library.  Fail the build instead of
# packaging a mismatched hash, entry count or ID set.
python3 "$ROOT/scripts/verify-library-manifest.py"

for arg in "$@"; do
    case "$arg" in
        --test) TEST_BUILD=1 ;;
        --universal) UNIVERSAL=1 ;;
        --install) INSTALL_APP=1 ;;
        --pkg) MAKE_PKG=1 ;;
        --zip) MAKE_ZIP=1 ;;
        --dmg) MAKE_DMG=1 ;;
        -h|--help)
            cat <<'USAGE'
Usage: ./build.sh [options]

Options:
  --test        Build the non-release self-test app in build-test/Poement-Test.app
                (compiles Tests/ with -D POEMENT_SELF_TESTS; no packaging/install)
  --universal   Build a universal (arm64 + x86_64) macOS binary
  --install     Copy the built Poement.app into /Applications (release only)
  --pkg         Build a double-click macOS installer in build/ (release only)
  --zip         Create a distributable zip archive in build/ (release only)
  --dmg         Build a styled drag-to-Applications disk image in build/ (release only)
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

if [[ "$TEST_BUILD" -eq 1 ]]; then
    if [[ "$INSTALL_APP" -eq 1 || "$MAKE_ZIP" -eq 1 || "$MAKE_PKG" -eq 1 || "$MAKE_DMG" -eq 1 ]]; then
        echo "ERROR: --test builds are non-release binaries and cannot be installed or packaged." >&2
        exit 1
    fi
    if [[ ! -d "$ROOT/Tests" ]]; then
        echo "ERROR: Tests/ directory is missing." >&2
        exit 1
    fi
    APP_NAME="Poement-Test.app"
    BUILD_DIR="$ROOT/build-test"
    COMPILE_FLAGS=(-D POEMENT_SELF_TESTS)
fi

APP_DIR="$BUILD_DIR/$APP_NAME"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RES_DIR="$CONTENTS_DIR/Resources"
DEFAULT_LIB_DIR="$RES_DIR/DefaultLibrary"

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RES_DIR" "$DEFAULT_LIB_DIR"
cp "$ROOT/Resources/AppIcon.icns" "$ROOT"/Resources/PoementMenuBarTemplate*.png "$RES_DIR/"

compile_arch() {
    local arch="$1"
    local out="$2"
    echo "Compiling Swift sources ($arch-apple-macosx$MIN_MACOS)..."
    if [[ "$TEST_BUILD" -eq 1 ]]; then
        # Test build: production sources + Tests/ with explicit test compilation.
        swiftc -O -swift-version 5 "${COMPILE_FLAGS[@]}" \
            -target "${arch}-apple-macosx${MIN_MACOS}" \
            -framework AppKit -framework QuartzCore -framework Vision \
            Sources/*.swift Tests/*.swift \
            -o "$out"
    else
        # Release build: production sources only, with no test sources, flags,
        # probes or test hooks compiled in.
        swiftc -O -swift-version 5 \
            -target "${arch}-apple-macosx${MIN_MACOS}" \
            -framework AppKit -framework QuartzCore \
            Sources/*.swift \
            -o "$out"
    fi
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
if [[ "$TEST_BUILD" -eq 1 ]]; then
    # The test bundle uses its own preferences domain so running tests can
    # never read or write the production Poement domain.
    /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.piankeshi.desktop.selftest" "$CONTENTS_DIR/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleName Poement Test" "$CONTENTS_DIR/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName Poement Test" "$CONTENTS_DIR/Info.plist"
fi

cp -R "$ROOT"/Resources/*.lproj "$RES_DIR/"

if [[ -f "$ROOT/data/public-poems.json" ]]; then
    cp "$ROOT/data/public-poems.json" "$DEFAULT_LIB_DIR/public-poems.json"
fi
if [[ -f "$ROOT/data/public-library-manifest.json" ]]; then
    cp "$ROOT/data/public-library-manifest.json" "$DEFAULT_LIB_DIR/public-library-manifest.json"
fi
if [[ -f "$ROOT/THIRD-PARTY-NOTICES.txt" ]]; then
    cp "$ROOT/THIRD-PARTY-NOTICES.txt" "$DEFAULT_LIB_DIR/THIRD-PARTY-NOTICES.txt"
fi

echo "Signing bundle (ad-hoc)..."
codesign --force --deep --sign - "$APP_DIR"

if [[ "$TEST_BUILD" -eq 1 ]]; then
    echo "Built TEST build (not for release): $APP_DIR"
else
    echo "Built: $APP_DIR"
fi

if [[ "$MAKE_ZIP" -eq 1 ]]; then
    ZIP_PATH="$BUILD_DIR/Poement-macos-${ARCH_LABEL}.zip"
    rm -f "$ZIP_PATH"
    ditto -c -k --sequesterRsrc --keepParent "$APP_DIR" "$ZIP_PATH"
    echo "Packaged: $ZIP_PATH"
fi

if [[ "$MAKE_PKG" -eq 1 ]]; then
    STAGE="$(mktemp -d)"
    trap 'rm -rf "$STAGE"' EXIT
    mkdir "$STAGE/root"
    ditto --norsrc --noextattr "$APP_DIR" "$STAGE/root/$APP_NAME"
    VERSION="$(plutil -extract CFBundleVersion raw "$CONTENTS_DIR/Info.plist")"
    # Never relocate the installation into another checkout or backup with the same bundle ID.
    pkgbuild --analyze --root "$STAGE/root" "$STAGE/components.plist"
    plutil -replace 0.BundleIsRelocatable -bool false "$STAGE/components.plist"
    plutil -replace 0.BundleOverwriteAction -string upgrade "$STAGE/components.plist"
    pkgbuild --root "$STAGE/root" --component-plist "$STAGE/components.plist" \
        --install-location /Applications --identifier com.piankeshi.desktop.pkg \
        --version "$VERSION" --ownership recommended "$BUILD_DIR/Poement-macos-${ARCH_LABEL}.pkg"
fi

if [[ "$MAKE_DMG" -eq 1 ]]; then
    "$ROOT/scripts/build-dmg.sh" \
        --app "$APP_DIR" \
        --output "$BUILD_DIR/Poement-macos-${ARCH_LABEL}.dmg"
fi

if [[ "$INSTALL_APP" -eq 1 ]]; then
    echo "Installing to /Applications/$APP_NAME..."
    rm -rf "/Applications/$APP_NAME"
    cp -R "$APP_DIR" "/Applications/$APP_NAME"
    echo "Installed: /Applications/$APP_NAME"
fi
