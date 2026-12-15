#!/usr/bin/env bash
# Reverse check for the production (release) app:
#   * both arm64 and x86_64 slices exist and verify
#   * no test switches, probe strings, test hooks/symbols or test markers
#   * no build-machine user-home absolute paths in either slice or in
#     app-owned text resources (system frameworks are never scanned)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="${1:-$ROOT/build/Poement.app}"
EXE="$APP/Contents/MacOS/Poement"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
# Construct the prefix so this checker itself stays clean under privacy-scan.
HOME_PREFIX="/Users"

if [[ ! -d "$APP" || ! -x "$EXE" ]]; then
    echo "ERROR: app or executable missing: $EXE" >&2
    exit 1
fi

codesign --verify --deep --strict "$APP"
ARCHS="$(lipo -archs "$EXE")"
for needed in arm64 x86_64; do
    if ! grep -qw "$needed" <<<"$ARCHS"; then
        echo "ERROR: release binary is missing $needed architecture (archs: $ARCHS)" >&2
        exit 1
    fi
done

cat > "$TMP/forbidden.txt" <<'EOF'
--self-test
--smoke-test
--benchmark
--management-test
--library-upgrade-test
--library-watch-test
--startup-test
--excerpt-test
--rc2-settings-test
--ui-acceptance-test
--desktop-menu-test
--legacy-recycle-probe
--settings-write-test
--settings-read-test
--lookup-test
--capture-screenshots
--capture-vertical-metrics
--capture-excerpt-screenshots
--capture-management-screenshots
--reader-render-test
--app-support-dir
--legacy-library-dir
--test-root
--old-public
--custom-library-dir
POEMENT_TEST_
POEMENT_RC4_
POEMENT_SELF_TESTS
MANAGEMENT-TEST ASSERT FAIL
MANAGEMENT-TEST FAIL
LIBRARY-TEST PASS
LIBRARY-TEST FAIL
LIBRARY-WATCH-TEST
RC2-TEST
EXCERPT-TEST
STARTUP-TEST
SMOKE-TEST
SELF-TEST PASS
ASSERT FAIL
LANGUAGE-PROBE
FOREGROUND-MOUSE
RC4-CAPTURE
RC4-MENU
UI-ACCEPTANCE
UI-MENU
UI-ALERT
UI171
testingEngine
testingStatusMenu
testingMenuObject
testingStatusItemButtonFrame
testingSuppressLanguageRestartPrompt
testingLanguageRestartPromptObserver
testingDisplayedPoems
testingDisplayedExcerpts
testingDisplayedAuthorsCount
testingDisplayedTrash
testingSelectedPoem
testingSelectedExcerpt
testingSelectedPoemKeys
testingSelectedTrashIDs
testingContextMenu
testingPerformContextItem
testingContextPayload
testingDestructiveAlertObserver
testingDestructiveEscUsed
testingShowDestructiveAlert
testingPermanentlyDelete
testingConfirmPermanentDelete
testingConfirmEmptyTrash
testingSelectExcerpt
testingSelectPoemKeys
testingCopySelectedExcerpt
testingGoToPoem
testingReaderTextView
testingListTable
testingSearchQuery
testingEmptyTrashButtonFrameInScreen
testingCanUndoManagement
testingUndoManagement
testingRevisitState
testingRevisitCandidateIDs
testingShowExcerpt
testingVerticalViewFrame
testingVerticalContentSize
testingVerticalView
testingContentStack
testingBodyScrollView
testingHoverCapsule
testingFavButton
testingCopyButton
testingExcerptSourceView
testingHeaderView
testingBodyView
testingDividerView
testingIsScrollableBody
testingGlassBackground
testingPaperBackground
testingDragOverlay
testingSealBadgeFrame
testingRootContainerBounds
testingScrollContainerFrame
testingEyebrowView
testingShowHoverCapsule
testHooks
TestHooks
PublicLibraryUpgradeHooks
ExcerptStoreTestHooks
PoemManagementStoreTestHooks
runSelfTest
runSmokeTest
runBenchmark
runLibraryUpgradeTest
runLibraryWatchTest
runStartupTest
runExcerptTest
runRC2SettingsTest
runManagementTest
runUIAcceptanceTest
runDesktopMenuTest
runLegacyRecycleProbe
runSettingsWriteProbe
runSettingsReadProbe
runLookupTest
runCaptureScreenshots
runCaptureVerticalMetrics
runCaptureExcerptScreenshots
runCaptureManagementScreenshots
testingBodyOutlinedView
testingVerticalPoemView
testingToastText
testingSelectCharacters
testingGlyphRect
testingGlyphCenter
testingSelectionRects
testingHitIndex
testingBodyGlyphBoxes
testingBodyText
testingReaderScrollView
testingReaderMetaText
testingReaderTitleText
testingMultiSelectContainerHidden
testingIsMultiSelectActive
testingMultiSelectTitle
testingMultiSelectSubtitle
testingActionBarHidden
testingFavButton
testingCopyButton
testingDeleteTrashButton
testingEmptyTrashButton
testingReaderTitleHidden
testingReaderScrollHidden
testingSessionLocked
readerLog
readerPixelStats
readerBodyCrop
readerOCR
readerSessionIsLocked
runReaderRenderTest
selectRowForTesting
scrollBodyForTesting
triggerViewAuthorForTesting
backToAuthorsForTesting
selectSectionForTesting
persistChanges
convenience init(settings: AppSettings, libraryDir: URL = LibraryStore.resolveLibraryDirectory(), persistChanges: Bool)
EOF

failed=0
for arch in arm64 x86_64; do
    lipo -thin "$arch" "$EXE" -output "$TMP/Poement-$arch"
    strings -a "$TMP/Poement-$arch" > "$TMP/strings-$arch.txt"
    while IFS= read -r needle; do
        [[ -z "$needle" ]] && continue
        if grep -Fq -- "$needle" "$TMP/strings-$arch.txt"; then
            echo "ERROR: forbidden release-binary content in $arch slice: $needle" >&2
            failed=1
        fi
    done < "$TMP/forbidden.txt"
    if grep -F "${HOME_PREFIX}/" "$TMP/strings-$arch.txt" > "$TMP/bad-paths-$arch.txt"; then
        echo "ERROR: build-machine absolute home path leaked in $arch slice:" >&2
        head -5 "$TMP/bad-paths-$arch.txt" >&2
        failed=1
    fi
    echo "RELEASE-BINARY slice=$arch size=$(stat -f %z "$TMP/Poement-$arch") strings=$(wc -l < "$TMP/strings-$arch.txt" | tr -d ' ')"
done

# App-owned text resources (never system frameworks): no user-home absolute
# paths or test environment variable names.
while IFS= read -r -d '' file; do
    case "$file" in
        */Contents/MacOS/Poement) continue ;;
    esac
    glob="$(printf '%s' "$file" | tr '[:upper:]' '[:lower:]')"
    case "$glob" in
        *.plist|*.strings|*.json|*.txt|*.md|*.html|*.xml|*.yml|*.yaml|*.sh|*.swift)
            if grep -F "${HOME_PREFIX}/" "$file" >/dev/null 2>&1; then
                echo "ERROR: build-machine home path leaked in resource: ${file#"$APP"/}" >&2
                failed=1
            fi
            if grep -Eq 'POEMENT_(TEST|RC4|SELF_TESTS)|--management-test|--library-upgrade-test|MANAGEMENT-TEST ASSERT FAIL' "$file" >/dev/null 2>&1; then
                echo "ERROR: test probe string found in resource: ${file#"$APP"/}" >&2
                failed=1
            fi
            ;;
    esac
done < <(find "$APP" -type f -print0)

if [[ "$failed" -ne 0 ]]; then
    echo "RELEASE-BINARY-CHECK FAILED" >&2
    exit 1
fi

echo "RELEASE-BINARY-CHECK PASS app=$APP archs=$ARCHS executable_sha256=$(shasum -a 256 "$EXE" | awk '{print $1}')"
