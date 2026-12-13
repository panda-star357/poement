#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_PATH="$ROOT/build/Poement.app"
OUT_PATH="$ROOT/build/Poement-macos-universal.dmg"
VOL_NAME="Poement"
BACKGROUND="$ROOT/Resources/dmg-background.png"
VOLUME_ICON="$ROOT/Resources/AppIcon.icns"

usage() {
    cat <<'USAGE'
Usage: scripts/build-dmg.sh [options]

Options:
  --app <path>         Poement.app to package (default: build/Poement.app)
  --output <path>      Output DMG (default: build/Poement-macos-universal.dmg)
  --background <path>  Background image (default: Resources/dmg-background.png)
  --volname <name>     Mounted volume name (default: Poement)
  -h, --help           Show this help
USAGE
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --app) APP_PATH="$2"; shift 2 ;;
        --output) OUT_PATH="$2"; shift 2 ;;
        --background) BACKGROUND="$2"; shift 2 ;;
        --volname) VOL_NAME="$2"; shift 2 ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown option: $1" >&2; usage >&2; exit 1 ;;
    esac
done

if [[ ! -d "$APP_PATH" ]]; then
    echo "App not found: $APP_PATH" >&2
    exit 1
fi
if [[ ! -f "$BACKGROUND" ]]; then
    echo "Background not found: $BACKGROUND" >&2
    exit 1
fi
if [[ ! -f "$VOLUME_ICON" ]]; then
    echo "Volume icon not found: $VOLUME_ICON" >&2
    exit 1
fi
if [[ -e "/Volumes/$VOL_NAME" ]]; then
    echo "A volume named '$VOL_NAME' is already mounted. Eject it and retry." >&2
    exit 1
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/poement-dmg.XXXXXX")"
MOUNT_POINT="/Volumes/$VOL_NAME"
VERIFY_MOUNT="$WORK/verify"
TEMP_DMG="$WORK/Poement-temp.dmg"
STAGE="$WORK/stage"
MOUNTED=0
VERIFY_MOUNTED=0

cleanup() {
    if [[ "$MOUNTED" -eq 1 ]]; then
        hdiutil detach "$MOUNT_POINT" -force >/dev/null 2>&1 || true
    fi
    if [[ "$VERIFY_MOUNTED" -eq 1 ]]; then
        hdiutil detach "$VERIFY_MOUNT" -force >/dev/null 2>&1 || true
    fi
    rm -rf "$WORK"
}
trap cleanup EXIT

echo "Staging $APP_PATH..."
mkdir -p "$STAGE/.background"
ditto --norsrc --noextattr "$APP_PATH" "$STAGE/Poement.app"
ln -s /Applications "$STAGE/Applications"
cp "$BACKGROUND" "$STAGE/.background/background.png"
cp "$VOLUME_ICON" "$STAGE/.VolumeIcon.icns"

# Give the disk image its own volume icon.
SetFile -c icnC "$STAGE/.VolumeIcon.icns" 2>/dev/null || true
SetFile -a C "$STAGE"
SetFile -a V "$STAGE/.background"

UNEXPECTED="$(find "$STAGE" -mindepth 1 -maxdepth 1 \
    ! -name '.background' ! -name '.VolumeIcon.icns' \
    ! -name 'Applications' ! -name 'Poement.app' -print)"
if [[ -n "$UNEXPECTED" ]]; then
    echo "Unexpected items in the DMG staging folder:" >&2
    echo "$UNEXPECTED" >&2
    exit 1
fi

echo "Creating writable disk image..."
hdiutil create \
    -volname "$VOL_NAME" \
    -srcfolder "$STAGE" \
    -ov -format UDRW -fs HFS+ \
    "$TEMP_DMG" >/dev/null

echo "Mounting disk image..."
hdiutil attach \
    -readwrite -noverify -noautoopen \
    "$TEMP_DMG" >/dev/null
MOUNTED=1
if [[ ! -d "$MOUNT_POINT" ]]; then
    echo "Expected the image at $MOUNT_POINT, but it mounted elsewhere." >&2
    exit 1
fi
SetFile -a C "$MOUNT_POINT"
echo "Volume icon attributes: $(GetFileInfo -a "$MOUNT_POINT")"

# Lay out the Finder window. The background is 660 x 420 pt; the Finder bounds
# include the title bar, so add its height to keep the artwork uncropped.
echo "Applying Finder window layout..."
osascript - "$VOL_NAME" <<'APPLESCRIPT'
on run argv
    set volumeName to item 1 of argv
    set targetBounds to {180, 140, 840, 588}
    tell application "Finder"
        activate
        tell disk volumeName
            open
            set current view of container window to icon view
            set toolbar visible of container window to false
            set statusbar visible of container window to false
            set bounds of container window to targetBounds
            set theViewOptions to the icon view options of container window
            set arrangement of theViewOptions to not arranged
            set icon size of theViewOptions to 128
            set text size of theViewOptions to 12
            set background picture of theViewOptions to file ".background:background.png"
            repeat 4 times
                set position of item "Poement.app" of container window to {170, 210}
                set position of item "Applications" of container window to {490, 210}
                delay 0.5
                set p1 to position of item "Poement.app" of container window
                set p2 to position of item "Applications" of container window
                if (item 1 of p1 = 170) and (item 2 of p1 = 210) and (item 1 of p2 = 490) and (item 2 of p2 = 210) then exit repeat
            end repeat
            update without registering applications
            delay 1
            close
        end tell
    end tell
end run
APPLESCRIPT

# Let Finder flush .DS_Store after closing the window.
for _ in 1 2 3 4 5; do
    [[ -f "$MOUNT_POINT/.DS_Store" ]] && break
    sleep 0.6
done
sync
sleep 1

echo "Verifying window geometry..."
GEOMETRY="$(osascript - "$VOL_NAME" <<'APPLESCRIPT'
on run argv
    set volumeName to item 1 of argv
    tell application "Finder"
        tell disk volumeName
            open
            set b to bounds of container window
            set theViewOptions to the icon view options of container window
            set p1 to position of item "Poement.app" of container window
            set p2 to position of item "Applications" of container window
            close
            return "bounds=" & (b as string) & " app=" & (p1 as string) & " applications=" & (p2 as string)
        end tell
    end tell
end run
APPLESCRIPT
)"
echo "$GEOMETRY"
if [[ "$GEOMETRY" != *"app=170210"* || "$GEOMETRY" != *"applications=490210"* ]]; then
    echo "Finder did not keep the intended icon positions." >&2
    exit 1
fi

# Finder consumes .VolumeIcon.icns while applying the layout on a writable
# volume. Put it back before converting to the read-only release image.
cp "$VOLUME_ICON" "$MOUNT_POINT/.VolumeIcon.icns"
SetFile -c icnC "$MOUNT_POINT/.VolumeIcon.icns"
SetFile -a C "$MOUNT_POINT"

# A pasted text clipping can appear while the writable image is open; never
# let Finder droppings reach the release.
find "$MOUNT_POINT" -maxdepth 1 -name '*.textClipping' -delete 2>/dev/null || true
UNEXPECTED_MOUNTED="$(find "$MOUNT_POINT" -mindepth 1 -maxdepth 1 \
    ! -name '.background' ! -name '.VolumeIcon.icns' ! -name '.DS_Store' \
    ! -name '.fseventsd' ! -name 'Applications' ! -name 'Poement.app' -print)"
if [[ -n "$UNEXPECTED_MOUNTED" ]]; then
    echo "Unexpected items on the mounted image:" >&2
    echo "$UNEXPECTED_MOUNTED" >&2
    exit 1
fi

echo "Detaching..."
hdiutil detach "$MOUNT_POINT" >/dev/null
MOUNTED=0

echo "Compressing disk image..."
rm -f "$OUT_PATH"
hdiutil convert "$TEMP_DMG" -format UDZO -imagekey zlib-level=9 -o "$OUT_PATH" >/dev/null
hdiutil verify "$OUT_PATH" >/dev/null

echo "Verifying final read-only image..."
mkdir -p "$VERIFY_MOUNT"
hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$VERIFY_MOUNT" "$OUT_PATH" >/dev/null
VERIFY_MOUNTED=1
FINAL_ITEMS="$(find "$VERIFY_MOUNT" -mindepth 1 -maxdepth 1 -exec basename {} \; | sort)"
if echo "$FINAL_ITEMS" | grep -v -E '^(\.background|\.VolumeIcon\.icns|\.DS_Store|\.fseventsd|Applications|Poement\.app)$' | grep -q .; then
    echo "Final image contains unexpected items:" >&2
    echo "$FINAL_ITEMS" >&2
    hdiutil detach "$VERIFY_MOUNT" -force >/dev/null 2>&1 || true
    VERIFY_MOUNTED=0
    exit 1
fi
test -f "$VERIFY_MOUNT/.background/background.png"
test -L "$VERIFY_MOUNT/Applications"
codesign --verify --deep --strict "$VERIFY_MOUNT/Poement.app"
if find "$VERIFY_MOUNT" -maxdepth 1 -name '*.textClipping' | grep -q .; then
    echo "Final image contains a stray text clipping." >&2
    hdiutil detach "$VERIFY_MOUNT" -force >/dev/null 2>&1 || true
    VERIFY_MOUNTED=0
    exit 1
fi
hdiutil detach "$VERIFY_MOUNT" >/dev/null
VERIFY_MOUNTED=0

# Ad-hoc sign the image so its integrity can be checked locally. This is not
# Developer ID signing and does not replace Apple notarization.
codesign --force --sign - "$OUT_PATH" >/dev/null 2>&1 || true

SIZE="$(du -h "$OUT_PATH" | awk '{print $1}')"
SHA="$(shasum -a 256 "$OUT_PATH" | awk '{print $1}')"
echo "Built: $OUT_PATH ($SIZE)"
echo "SHA-256: $SHA"
