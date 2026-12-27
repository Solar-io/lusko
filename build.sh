#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Vorssaint

# Builds Vorssaint, assembles the .app bundle, signs it and (with --install)
# installs it into /Applications.
#
# The bundle is staged in a temporary directory outside ~/Documents: folders synced
# by File Provider gain xattrs (com.apple.provenance etc.) that invalidate codesign.
set -euo pipefail
cd "$(dirname "$0")"

# The icon catalog and the bundle are staged in temp dirs; sweep both however
# the script ends.
ICON_TMP=""
STAGE_TMP=""

cleanup() {
    [[ -n "$ICON_TMP" ]] && rm -rf "$ICON_TMP"
    [[ -n "$STAGE_TMP" ]] && rm -rf "$STAGE_TMP"
    return 0
}
trap cleanup EXIT
# zsh runs the EXIT trap when the script is hung up, but not when it is
# interrupted or terminated; route those through exit so a Ctrl-C partway
# into the build sweeps like any other ending.
trap 'exit 1' INT TERM HUP

# Flags: --dev builds the local-only "Lusko (Developer)" variant (its own  # LUSKO: renamed, docs/lusko/BRANDING.md §1
# bundle id, so it coexists with the official app); --install puts it in /Applications.
DEV=0
INSTALL=0
WITH_REPORTS=0
TEST=0
NO_RCLONE=0
TEST_ARGS=()
for arg in "$@"; do
    case "$arg" in
        --dev)     DEV=1 ;;
        --install) INSTALL=1 ;;
        --with-reports) WITH_REPORTS=1 ;;  # LUSKO: require the report settings from the environment (see below)
        --no-rclone) NO_RCLONE=1 ;;  # LUSKO: variant without Contents/Helpers/lusko-rclone and with the self-updater off
        --test)    TEST=1 ;;
        --test-suite=*) TEST=1; TEST_ARGS+=("--suite=${arg#*=}") ;;
        --list-tests) TEST=1; TEST_ARGS+=(--list) ;;
    esac
done

if (( DEV )); then
    APP_NAME="Lusko (Developer)"  # LUSKO: dev variant renamed (2026-10-11); never touches Lusko.app or Vorssaint (Developer).app
    EXECUTABLE="LuskoDeveloper"  # LUSKO: so stop_process (pkill -x) never hits a pre-rename VorssaintDeveloper
    # LUSKO: our identifier for the dev variant too, so a --dev --install on
    # a build host does not register a status item, TCC grants and a login item
    # under the OFFICIAL app's identity. Safe to change here because the
    # DEV path below also rewrites the fan-control daemon's Label and
    # MachServices name to match $FAN_HELPER_ID; the release path does not.
    APP_BUNDLE_ID="cloud.noet.lusko.dev"
    BUILD_VARIANT_FLAGS=(-D VORSSAINT_DEVELOPMENT)
    APP_OPTIMIZATION_FLAGS=(-Onone)
    BUILD_CONFIGURATION="debug"
else
    APP_NAME="Lusko"  # LUSKO: builds build/stage/Lusko.app; --install writes /Applications/Lusko.app, never the official Vorssaint.app
    EXECUTABLE="Lusko"  # LUSKO: must match CFBundleExecutable in Resources/Info.plist; stop_process does pkill -x on it
    # LUSKO: deliberately NOT changed. The release app's identifier is
    # cloud.noet.lusko and comes from Resources/Info.plist, which this path
    # copies verbatim. This variable only feeds $FAN_HELPER_ID and
    # $NOW_PLAYING_ADAPTER_ID below, and the fan-control daemon's plist
    # carries its Label as literal text (Resources/com.vorssaint.utils.fan-control.plist)
    # which the release path never rewrites — changing this line would name
    # the staged plist cloud.noet.lusko.fan-control.plist while the Label
    # inside it still said com.vorssaint.utils.fan-control, and launchd
    # refuses that mismatch. So the fan helper keeps that label; the app it
    # accepts is Info.plist's identifier (see FAN_APP_ID below).
    APP_BUNDLE_ID="com.vorssaint.utils"
    BUILD_VARIANT_FLAGS=()
    APP_OPTIMIZATION_FLAGS=(-O)
    BUILD_CONFIGURATION="release"
fi
# LUSKO: --no-rclone compiles LuskoUpdateService inert (it must never update itself back into a build that has rclone)
(( NO_RCLONE )) && BUILD_VARIANT_FLAGS+=(-D LUSKO_NO_RCLONE)
FAN_HELPER_ID="$APP_BUNDLE_ID.fan-control"
# Now Playing is read through /usr/bin/perl loading this library; see
# Sources/NowPlayingAdapter. Staged under Contents/Frameworks, signed on its own.
NOW_PLAYING_ADAPTER_ID="$APP_BUNDLE_ID.now-playing"
NOW_PLAYING_ADAPTER="libVorssaintNowPlaying.dylib"
TARGET="arm64-apple-macosx14.0"
ENTITLEMENTS="Resources/Vorssaint.entitlements"
# LUSKO: override with LUSKO_SIGNING_IDENTITY; the default is the stable self-signed identity Tools/setup-signing.sh creates.
LEGACY_IDENTITY="${LUSKO_SIGNING_IDENTITY:-Vorssaint Utils Signing}"

# LUSKO: mixer-devid stays out of the search list; a locked keychain there prompts on every keychain search by any app
LUSKO_KEYCHAIN="${LUSKO_SIGNING_KEYCHAIN:-$HOME/Library/Keychains/mixer-devid.keychain-db}"
[[ ! -f "$LUSKO_KEYCHAIN" ]] || export LUSKO_CODESIGN_KC_ARG="--keychain=$LUSKO_KEYCHAIN"

developer_id_identity() {
    security find-identity -v -p codesigning ${${LUSKO_CODESIGN_KC_ARG:-}#--keychain=} 2>/dev/null \
        | grep 'Developer ID Application' \
        | head -1 \
        | sed -E 's/.*"(.*)".*/\1/' || true
}

# A find-identity listing also names certificates codesign then rejects (an
# expired one fails the build with errSecInternalComponent), and -v excludes
# every self-signed one; ask codesign itself with a throwaway copy of /bin/echo.
legacy_identity_installed() {
    local probe signed=1
    # A locked keychain still lists its identities but cannot sign with them,
    # and this one is locked after every reboot; unlock it before asking.
    # The password is LUSKO_SIGNING_KEYCHAIN_PASSWORD, else the one Tools/setup-signing.sh stored next to the
    # keychain when it made it. Nothing is hard-coded; with neither, the unlock is skipped.
    local lkc="$HOME/Library/Keychains/vorssaint-signing.keychain-db" lpw="${LUSKO_SIGNING_KEYCHAIN_PASSWORD:-}"
    [[ -n "$lpw" || ! -r "$lkc.pass" ]] || lpw="$(<"$lkc.pass")"
    [[ -z "$lpw" ]] || security unlock-keychain -p "$lpw" "$lkc" 2>/dev/null || true
    probe="$(mktemp)"
    cp /bin/echo "$probe"
    /usr/bin/codesign --force --strip-disallowed-xattrs --sign "$LEGACY_IDENTITY" "$probe" \
        >/dev/null 2>&1 && signed=0
    rm -f "$probe"
    return $signed
}

# Any build that lands in /Applications needs a stable signature, not just the
# Developer one: macOS ties Accessibility and Screen Recording grants to the
# exact binary hash, so an ad-hoc rebuild orphans them while System Settings
# keeps showing them as granted, and no new prompt ever appears. A plain
# --install strands them under the released bundle id, on the app the user
# actually relies on. When no identity is installed, create the stable local one
# up front instead of falling through to ad-hoc — setup-signing.sh is free,
# offline and idempotent. Gating on the install rather than the variant keeps
# this off CI, where neither ci.yml nor release.yml passes --install.
if (( DEV || INSTALL )) && [[ -z "$(developer_id_identity)" ]] \
    && ! legacy_identity_installed; then
    echo "▸ No signing identity installed; creating the stable local one…"
    if ! ./Tools/setup-signing.sh; then
        echo "  ⚠ Tools/setup-signing.sh failed; signing ad-hoc instead." >&2
        echo "    Accessibility and Screen Recording grants will not survive rebuilds:" >&2
        echo "    System Settings will show them as granted while the app is not trusted." >&2
        echo "    After fixing the identity, clear the stale grant once with:" >&2
        echo "      tccutil reset Accessibility $APP_BUNDLE_ID" >&2
    fi
fi

codesign_with_timestamp_retry() {
    local attempt
    for attempt in 1 2 3; do
        if /usr/bin/codesign ${LUSKO_CODESIGN_KC_ARG:-} "$@"; then  # LUSKO: names mixer-devid, which is not in the search list
            return 0
        fi
        if (( attempt < 3 )); then
            echo "  Developer ID signing failed; retrying ($((attempt + 1))/3)"
            sleep "$attempt"
        fi
    done
    return 1
}

write_swift_output_file_map() {
    local output_file="$1"
    local object_dir="$2"
    shift 2
    local source artifact

    {
        print -r -- "{"
        print -r -- "  \"\": {"
        print -r -- "    \"swift-dependencies\": \"$object_dir/master.swiftdeps\""
        print -r -- "  }"
        for source in "$@"; do
            artifact="${source//\//__}"
            artifact="${artifact%.swift}"
            print -r -- ","
            print -r -- "  \"$source\": {"
            print -r -- "    \"object\": \"$object_dir/$artifact.o\","
            print -r -- "    \"swift-dependencies\": \"$object_dir/$artifact.swiftdeps\""
            print -r -- "  }"
        done
        print -r -- "}"
    } > "$output_file"
}

finalize_installed_bundle_after_child() {
    local bundle="$1"
    local helper="$bundle/Contents/Library/LaunchServices/$FAN_HELPER_ID"
    local adapter="$bundle/Contents/Frameworks/$NOW_PLAYING_ADAPTER"
    local devid
    devid="$(developer_id_identity)"
    [[ -z "$devid" || ! -x ./Tools/lusko-signing-keychain.sh ]] || ./Tools/lusko-signing-keychain.sh  # LUSKO: this path signs without passing the main signing block

    echo "▸ Finalizing installed signature…"
    sleep 3
    if [[ -n "$devid" ]]; then
        [[ -f "$helper" ]] && codesign_with_timestamp_retry --force --strip-disallowed-xattrs \
            --options runtime --timestamp --identifier "$FAN_HELPER_ID" --sign "$devid" "$helper"
        [[ -f "$adapter" ]] && codesign_with_timestamp_retry --force --strip-disallowed-xattrs \
            --options runtime --timestamp --identifier "$NOW_PLAYING_ADAPTER_ID" --sign "$devid" "$adapter"
        codesign_with_timestamp_retry --force --strip-disallowed-xattrs --options runtime --timestamp \
            --entitlements "$ENTITLEMENTS" --sign "$devid" "$bundle"
    elif legacy_identity_installed; then
        [[ -f "$helper" ]] && /usr/bin/codesign --force --strip-disallowed-xattrs \
            --identifier "$FAN_HELPER_ID" --sign "$LEGACY_IDENTITY" "$helper"
        [[ -f "$adapter" ]] && /usr/bin/codesign --force --strip-disallowed-xattrs \
            --identifier "$NOW_PLAYING_ADAPTER_ID" --sign "$LEGACY_IDENTITY" "$adapter"
        /usr/bin/codesign --force --strip-disallowed-xattrs --sign "$LEGACY_IDENTITY" "$bundle"
    else
        [[ -f "$helper" ]] && /usr/bin/codesign --force --strip-disallowed-xattrs \
            --identifier "$FAN_HELPER_ID" --sign - "$helper"
        [[ -f "$adapter" ]] && /usr/bin/codesign --force --strip-disallowed-xattrs \
            --identifier "$NOW_PLAYING_ADAPTER_ID" --sign - "$adapter"
        /usr/bin/codesign --force --strip-disallowed-xattrs --sign - "$bundle"
    fi
    [[ -f "$helper" ]] && /usr/bin/codesign --verify --strict "$helper"
    [[ -f "$adapter" ]] && /usr/bin/codesign --verify --strict "$adapter"
    /usr/bin/codesign --verify --deep --strict "$bundle"
    echo "✓ Signature ready: $bundle"
}

if (( INSTALL && ! TEST )) && [[ "${VORSSAINT_INSTALL_CHILD:-0}" != "1" ]]; then
    VORSSAINT_INSTALL_CHILD=1 "$0" "$@"
    child_status=$?
    if (( child_status != 0 )); then
        exit "$child_status"
    fi
    finalize_installed_bundle_after_child "/Applications/$APP_NAME.app"
    exit 0
fi

# Prefer the macOS 26 SDK when present: the 27 SDK turns SwiftUI property wrappers
# into macros (SwiftUIMacros plugin) that the Command Line Tools cannot load yet.
PINNED_SDK="/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk"
if [[ -n "${DEVELOPER_DIR:-}" ]]; then
    SDK="$(xcrun --show-sdk-path)"
elif [[ -d "$PINNED_SDK" ]]; then
    SDK="$PINNED_SDK"
else
    SDK="$(xcrun --show-sdk-path)"
fi
SDK_COMPAT_FLAGS=()
VM_STATISTICS_COMPAT_FLAGS=(-I Sources/VMStatisticsCompat)
HID_EVENT_SYSTEM_FLAGS=(-I Sources/HIDEventSystem)

# LUSKO: the report sender's sealed box (Vendor/sealedbox/README.md). swiftc does not compile C, so the vendored
# TweetNaCl + BLAKE2 sources and our glue are built to objects here and handed to swiftc with their module map.
SEALEDBOX_FLAGS=(-I Vendor/sealedbox)
SEALEDBOX_OBJECTS=()
build_sealedbox() {
    local dir="Vendor/sealedbox" out="build/objects/sealedbox" src obj
    mkdir -p "$out"
    SEALEDBOX_OBJECTS=()
    for src in tweetnacl blake2b-ref lusko_sealedbox; do
        obj="$out/$src.o"
        # The two vendored files are upstream's code, unmodified: their -Wextra noise is not ours to fix.
        local warn=(-Wall -Wextra -Werror)
        [[ "$src" != lusko_sealedbox ]] && warn=(-w)
        clang -c -O2 "${warn[@]}" -target "$TARGET" -isysroot "$SDK" -I "$dir" "$dir/$src.c" -o "$obj" || return 1
        SEALEDBOX_OBJECTS+=("$obj")
    done
}
if [[ "$SDK" == "$PINNED_SDK" ]]; then
    # Swift 6.4 can read the SDK 26 interfaces when given their compiler version.
    SDK_COMPAT_FLAGS=(-Xfrontend -interface-compiler-version -Xfrontend 6.3.2)
fi

# The defaults migrations under test need a real UserDefaults suite, and every
# suite leaves an empty plist in ~/Library/Preferences. The tests already clear
# the domains, but cfprefsd writes the emptied file back out around the time the
# process that owned it exits, so only a caller that outlives the run can remove
# them. `PreferenceNamespaceTests` scans every compiled Swift test file against
# these namespaces, which keeps this sweep complete without a second list.
discard_test_preferences() {
    local preferences="${1:-$HOME/Library/Preferences}" name attempt
    local survivors=0 quiet_passes=0
    # cfprefsd can recreate an emptied domain after the first removal. Require
    # two quiet checks, but keep a hard limit so persistent failures still fail CI.
    for attempt in {1..10}; do
        for name in "vorss.tests." "com.vorssaint.tests."; do
            rm -f "$preferences"/$name*.plist(N)
        done
        rm -f "$preferences/metrics-tests.plist"
        sleep 0.2
        survivors=$(find "$preferences" -maxdepth 1 \
            \( -name "vorss.tests.*.plist" -o -name "com.vorssaint.tests.*.plist" \
               -o -name "metrics-tests.plist" \) 2>/dev/null | wc -l | tr -d ' ')
        if [[ "$survivors" == "0" ]]; then
            quiet_passes=$((quiet_passes + 1))
            if (( quiet_passes == 2 )); then return 0; fi
        else
            quiet_passes=0
        fi
    done
    echo "✗ test preferences did not settle in $preferences ($survivors remaining)" >&2
    return 1
}

# Standalone automated tests: pure contracts plus isolated disk, subprocess,
# keyboard-data and media fixtures. No application windows or device capture.
if (( TEST )); then
    python3 Tests/generate_sources.py
    TEST_OBJECT_DIR="build/objects/tests"
    mkdir -p "$TEST_OBJECT_DIR"
    TEST_SOURCES=(
        Sources/Vorssaint/Services/Media/MediaSupport.swift
        Sources/Vorssaint/Services/Media/MediaService.swift  # LUSKO: the Converter's tests convert real video through it
        Sources/Vorssaint/Services/Media/MediaVideoTargetEncoder.swift
        Sources/Vorssaint/Core/QuitProtectionSupport.swift
        Sources/Vorssaint/Core/QuitProtectionStrings.swift
        Sources/Vorssaint/Core/Defaults.swift
        Sources/Vorssaint/Core/NotchStrings.swift
        Sources/Vorssaint/Core/NotchTourStrings.swift
        Sources/Vorssaint/Core/NotchEditorStrings.swift
        Sources/Vorssaint/UI/Settings/NotchSettingsTabRow.swift
        Sources/Vorssaint/Core/NotchActivityStrings.swift
        Sources/Vorssaint/Services/Notch/NotchTimerSupport.swift
        Sources/Vorssaint/Services/Notch/NotchAppFullscreen.swift
        Sources/Vorssaint/Services/Notch/NotchTimerAlert.swift
        Sources/Vorssaint/UI/Notch/NotchIslandAlert.swift
        Sources/Vorssaint/Services/Notch/NotchAccessorySupport.swift
        Sources/Vorssaint/Services/Notch/NotchAccessoryConnectionMonitor.swift
        Sources/Vorssaint/Services/QuickTools/CameraPreviewSupport.swift
        Sources/Vorssaint/Core/NotchMusicExtrasStrings.swift
        Sources/Vorssaint/Core/NotchClipboardSizeStrings.swift
        Sources/Vorssaint/Services/Notch/NotchLyricsSupport.swift
        Sources/Vorssaint/Services/Notch/NotchQueueSupport.swift
        Sources/Vorssaint/Services/Notch/NotchPreferredPlayer.swift
        Sources/Vorssaint/Core/NotchFilesStrings.swift
        Sources/Vorssaint/Core/NotchWatchStrings.swift
        Sources/Vorssaint/Services/Notch/NotchWatchSupport.swift
        Sources/Vorssaint/Core/NotchMascotStrings.swift
        Sources/Vorssaint/Services/Notch/NotchMascotSupport.swift
        Sources/Vorssaint/Services/CommandBar/CommandBarDropletMotion.swift
        Sources/Vorssaint/Services/Notch/NotchFileToolsSupport.swift
        Sources/Vorssaint/Services/Notch/NotchDownloadSupport.swift
        Sources/Vorssaint/Services/Notch/NotchDownloadProgressObserver.swift
        Sources/Vorssaint/Core/NotchCalendarStrings.swift
        Sources/Vorssaint/Core/NotchNotificationStrings.swift
        Sources/Vorssaint/Core/NotchGestureStrings.swift
        Sources/Vorssaint/Core/NotchAgentStrings.swift
        Sources/Vorssaint/Core/CodexAccountStrings.swift
        Sources/Vorssaint/Core/ClaudeAccountStrings.swift
        Sources/Vorssaint/Services/Notch/NotchAgentSupport.swift
        Sources/Vorssaint/Core/NotchLockScreenStrings.swift
        Sources/Vorssaint/Services/Notch/NotchLockScreenSupport.swift
        Sources/Vorssaint/Services/AgentUsage/AgentUsageModels.swift
        Sources/Vorssaint/Services/AgentUsage/AgentPricing.swift
        Sources/Vorssaint/Services/AgentUsage/AgentLogObject.swift
        Sources/Vorssaint/Services/AgentUsage/AgentLogParser.swift
        Sources/Vorssaint/Services/AgentUsage/Harness/AgentHarnessReader.swift
        Sources/Vorssaint/Services/AgentUsage/Harness/ClaudeReader.swift
        Sources/Vorssaint/Services/AgentUsage/Harness/CodexReader.swift
        Sources/Vorssaint/Services/AgentUsage/Harness/OpenCodeReader.swift
        Sources/Vorssaint/Services/AgentUsage/Harness/CopilotReader.swift
        Sources/Vorssaint/Services/AgentUsage/Harness/CursorReader.swift
        Sources/Vorssaint/Services/AgentUsage/Harness/CursorTranscriptAccess.swift
        Sources/Vorssaint/Services/AgentUsage/AgentUsageSummary.swift
        Sources/Vorssaint/Services/AgentUsage/AgentUsageStore.swift
        Sources/Vorssaint/Services/AgentUsage/AgentUsageArchive.swift
        Sources/Vorssaint/Services/AgentUsage/AgentClaudeAppUsage.swift
        Sources/Vorssaint/Services/AgentUsage/AgentCLIConversation.swift
        Sources/Vorssaint/Services/AgentUsage/AgentClaudeServer.swift
        Sources/Vorssaint/Services/AgentUsage/ClaudeAccountProfile.swift
        Sources/Vorssaint/Services/AgentUsage/AgentCodexServer.swift
        Sources/Vorssaint/Services/AgentUsage/CodexAccountLimits.swift
        Sources/Vorssaint/Services/AgentUsage/CodexProfileLimitsService.swift
        Sources/Vorssaint/Services/AgentUsage/AgentOpenCodeReader.swift
        Sources/Vorssaint/Services/Notch/NotchGestureSupport.swift
        Sources/Vorssaint/Services/Notch/NotchSectionPaging.swift
        Sources/Vorssaint/Services/Notch/NotchSliderEditing.swift
        Sources/Vorssaint/Services/Notch/NotchNotificationSupport.swift
        Sources/Vorssaint/Services/Notch/NotchNotificationReaderCore.swift
        Sources/Vorssaint/Services/Notch/NotchCalendarSupport.swift
        Sources/Vorssaint/Services/Notch/NotchKeepAwakeSupport.swift
        Sources/Vorssaint/Services/Notch/NotchSupport.swift
        Sources/Vorssaint/Services/Notch/NotchAudioLevelSupport.swift
        Sources/Vorssaint/Services/Notch/NotchVolumeKeyGate.swift
        Sources/Vorssaint/Services/Notch/NotchMusicSupport.swift
        Sources/Vorssaint/UI/Notch/NotchDecorativeClock.swift
        Sources/Vorssaint/Services/Notch/NotchBrowserArtworkSupport.swift
        Sources/Vorssaint/UI/Notch/NotchEqualizerBars.swift
        Sources/Vorssaint/UI/Notch/NotchScrollEdgeFade.swift
        Sources/Vorssaint/UI/ScrollReveal.swift
        Sources/Vorssaint/UI/Notch/NotchAgentComponents.swift
        Sources/Vorssaint/UI/Notch/NotchAgentAnimationView.swift
        Sources/Vorssaint/UI/WindowVisibilityReader.swift
        Sources/Vorssaint/Services/Notch/NotchMusicAutomationSupport.swift
        Sources/Vorssaint/Services/Notch/NotchMusicAutomation.swift
        Sources/Vorssaint/Services/Notch/NotchPlaybackSource.swift
        Sources/Vorssaint/Services/Notch/NotchPlaybackCommand.swift
        Sources/Vorssaint/Services/Notch/NotchMusicCommandWriter.swift
        Sources/Vorssaint/Core/FeatureCatalog.swift
        Sources/Vorssaint/Core/FeaturePresets.swift
        Sources/Vorssaint/Core/FeatureHubStrings.swift
        Sources/Vorssaint/Core/MixerScreenSharingStrings.swift
        Sources/Vorssaint/Core/ShortcutSettingsStrings.swift
        Sources/Vorssaint/Core/SettingsBackupSupport.swift
        Sources/Vorssaint/Core/BackupStrings.swift
        Sources/Vorssaint/Core/SnippetStrings.swift
        Sources/Vorssaint/Core/AlertSoundStrings.swift
        Sources/Vorssaint/Core/BrightnessStrings.swift
        Sources/Vorssaint/Core/MediaImageStrings.swift
        Sources/Vorssaint/Core/QuickToggleStrings.swift
        Sources/Vorssaint/Core/ScreenshotStrings.swift
        Sources/Vorssaint/Core/RecentCaptureStrings.swift
        Sources/Vorssaint/Core/RecorderStrings.swift
        Sources/Vorssaint/Core/RecorderShareStrings.swift
        Sources/Vorssaint/Core/RecorderPrompterStrings.swift  # LUSKO: teleprompter
        Sources/Vorssaint/Core/CameraPreviewStrings.swift
        Sources/Vorssaint/Core/WallpaperStrings.swift
        Sources/Vorssaint/Services/Wallpaper/WallpaperSupport.swift
        Sources/Vorssaint/Core/ScratchpadStrings.swift
        Sources/Vorssaint/Core/ScratchpadRichStrings.swift
        Sources/Vorssaint/Core/FinderRenameStrings.swift
        Sources/Vorssaint/Core/CommandBarStrings.swift
        Sources/Vorssaint/Core/FeedbackStrings.swift
        Sources/Vorssaint/Core/RadialMenuStrings.swift
        Sources/Vorssaint/Core/MenuBarAppearanceStrings.swift
        Sources/Vorssaint/Core/MenuBarIndicatorStrings.swift
        Sources/Vorssaint/Core/AppAppearance.swift
        Sources/Vorssaint/Core/AppearanceStrings.swift
        Sources/Vorssaint/Core/GeneralSettingsStrings.swift
        Sources/Vorssaint/Core/SettingsPageStrings.swift
        Sources/Vorssaint/Core/BatteryTimeStrings.swift
        Sources/Vorssaint/Core/CPUCoreStrings.swift
        Sources/Vorssaint/Core/MonitorLayoutStrings.swift
        Sources/Vorssaint/Core/KeepAwakeStrings.swift
        Sources/Vorssaint/Core/BluetoothSleepStrings.swift
        Sources/Vorssaint/Core/PermissionGuideStrings.swift
        Sources/Vorssaint/Core/PermissionGuideSupport.swift
        Sources/Vorssaint/Core/FanControlStrings.swift
        Sources/Vorssaint/Core/ConnectedDevicesStrings.swift
        Sources/Vorssaint/Services/FanControl/FanControlSupport.swift
        Sources/Vorssaint/Services/FanControl/FanControlResumeSupport.swift
        Sources/Vorssaint/Services/FanControl/FanControlSigning.swift
        Sources/Vorssaint/Services/FanControl/FanControlXPC.swift
        Sources/Vorssaint/Services/Snippets/TextSnippetSupport.swift
        Sources/Vorssaint/Services/RadialMenu/RadialMenuSupport.swift
        Sources/Vorssaint/Services/QuickTools/ScratchpadSupport.swift
        Sources/Vorssaint/Services/QuickTools/ScratchpadFont.swift
        Sources/Vorssaint/UI/PlainTextEditor.swift
        Sources/Vorssaint/UI/Scratchpad/RichTextEditor.swift
        Sources/Vorssaint/Services/QuickTools/ScratchpadStore.swift
        Sources/Vorssaint/Services/QuickTools/ScratchpadRichPalette.swift
        Sources/Vorssaint/Services/QuickTools/ScratchpadRichText.swift
        Sources/Vorssaint/Services/QuickTools/ScratchpadRichMarkdown.swift
        Sources/Vorssaint/Services/QuickTools/ScratchpadRichMarkdownExport.swift
        Sources/Vorssaint/Services/QuickTools/ScratchpadRichEdit.swift
        Sources/Vorssaint/Services/QuickTools/ScratchpadRichBridge.swift
        Sources/Vorssaint/Services/QuickTools/ScratchpadRichSupport.swift
        Sources/Vorssaint/Services/KillProcess/KillProcessSupport.swift
        Sources/Vorssaint/Services/Recorder/RecorderSupport.swift
        Sources/Vorssaint/Services/Recorder/RecorderPrompter.swift  # LUSKO: teleprompter
        Sources/Vorssaint/Services/Recorder/RecorderSampleTiming.swift
        Sources/Vorssaint/Services/Recorder/RecorderWriter.swift
        Sources/Vorssaint/Services/Recorder/RecorderCaptureEngine.swift
        Sources/Vorssaint/Core/RecorderExportStrings.swift
        Sources/Vorssaint/Services/Recorder/RecorderComposer.swift
        Sources/Vorssaint/Services/Recorder/RecorderComposerPlan.swift
        Sources/Vorssaint/Services/Recorder/RecorderCursorSprite.swift
        Sources/Vorssaint/Services/Recorder/RecorderTextRenderer.swift
        Sources/Vorssaint/Services/Recorder/RecorderImageRenderer.swift
        Sources/Vorssaint/Services/Recorder/RecorderExporter.swift
        Sources/Vorssaint/Services/Recorder/RecorderAudioStretch.swift  # LUSKO: retimed sound rendered by us
        Sources/Vorssaint/Services/Recorder/RecorderGIFClipboard.swift
        Sources/Vorssaint/Services/Recorder/RecorderGIFWriter.swift
        Sources/Vorssaint/Services/Recorder/RecorderGIFWorkspace.swift
        Sources/Vorssaint/Services/Recorder/RecorderComposition.swift
        Sources/Vorssaint/Services/Recorder/RecordingSharingSupport.swift
        Sources/Vorssaint/Services/PrivateFileStore.swift
        Sources/Vorssaint/Services/Recorder/RecorderTakeStore.swift
        Sources/Vorssaint/Services/Recorder/RecorderPresetImageStore.swift
        Sources/Vorssaint/Services/Recorder/RecorderMotion.swift
        Sources/Vorssaint/Services/Recorder/RecorderPointerTrack.swift
        Sources/Vorssaint/Services/Recorder/RecorderTypingTrack.swift
        Sources/Vorssaint/Services/Recorder/RecorderTimeline.swift
        Sources/Vorssaint/Services/Recorder/RecorderTimeMap.swift
        Sources/Vorssaint/Services/Recorder/RecorderTextOverlay.swift
        Sources/Vorssaint/Services/Recorder/RecorderImageOverlay.swift
        Sources/Vorssaint/Services/Recorder/RecorderBlurRegion.swift
        Sources/Vorssaint/Services/Recorder/RecorderEditDocument.swift
        Sources/Vorssaint/Services/Recorder/RecorderEditHistory.swift
        Sources/Vorssaint/Services/Recorder/RecorderOrientation.swift
        Sources/Vorssaint/Services/Recorder/RecorderClipJoin.swift
        Sources/Vorssaint/Core/AppInfo.swift
        Sources/Vorssaint/Core/GlobalShortcut.swift
        Sources/Vorssaint/Core/ModifierKeyShortcut.swift  # LUSKO: lone modifier shortcuts
        Sources/Vorssaint/Core/SymbolicHotKeys.swift
        Sources/Vorssaint/Services/SystemShortcutTakeoverSupport.swift
        Sources/Vorssaint/Services/SystemShortcutTakeover.swift
        Sources/Vorssaint/Core/Localization.swift
        Sources/Vorssaint/Core/Localizations/Strings+*.swift
        Sources/Vorssaint/Core/FeatureStrings.swift
        Sources/Vorssaint/Core/KillProcessStrings.swift
        Sources/Vorssaint/Core/PortManagerStrings.swift
        Sources/Vorssaint/Core/WhatsAppDownloadStrings.swift
        Sources/Vorssaint/Core/WhatsAppOrganizerStrings.swift
        Sources/Vorssaint/Core/ReleaseNotes.swift
        Sources/Vorssaint/Core/ReleaseDigest.swift
        Sources/Vorssaint/Core/ReleaseChangeAliases.swift
        Sources/Vorssaint/Core/WhatsNewStrings.swift
        Sources/Vorssaint/Core/URLCleaning.swift
        Sources/Vorssaint/Services/GeneralPasteboardAccess.swift
        Sources/Vorssaint/Services/Clipboard/ClipboardHistoryWrite.swift
        Sources/Vorssaint/Services/Audio/AirPlayRouteManager.swift
        Sources/Vorssaint/Services/Audio/MixerRoutingSupport.swift
        Sources/Vorssaint/Services/Audio/MusicLaunchSupport.swift
        Sources/Vorssaint/Services/Bluetooth/BluetoothSleepSupport.swift
        Sources/Vorssaint/UI/MenuPanel/MixerPercentNativeTextField.swift
        Sources/Vorssaint/UI/MenuPanel/MixerAppDragSource.swift
        Sources/Vorssaint/Services/Audio/BoostLimiter.swift
        Sources/Vorssaint/Services/Audio/MixerRender.swift
        Sources/Vorssaint/Services/Audio/PreciseVolumeRollerSupport.swift
        Sources/Vorssaint/Services/DockPreview/DockPreviewSupport.swift
        Sources/Vorssaint/Services/DockPreview/DockAutohideHold.swift
        Sources/Vorssaint/Services/SpacesOrder/SpacesOrderHold.swift
        Sources/Vorssaint/Services/Homebrew/HomebrewSupport.swift
        Sources/Vorssaint/Services/Homebrew/HomebrewEnvironment.swift
        Sources/Vorssaint/Services/AppUpdates/AppUpdatesSupport.swift
        Sources/Vorssaint/Services/AppUpdates/AppUpdateFeedSupport.swift
        Sources/Vorssaint/Core/AppUpdateStrings.swift
        Sources/Vorssaint/Core/DiskImageInstallerStrings.swift
        Sources/Vorssaint/Services/DiskImageInstaller/DiskImageInstallerSupport.swift
        Sources/Vorssaint/UI/NonModalAlert.swift
        Sources/Vorssaint/Services/Clipboard/ClipboardHistorySupport.swift
        Sources/Vorssaint/Core/ColorValue.swift
        Sources/Vorssaint/Services/Clipboard/ClipboardAutoClearSupport.swift
        Sources/Vorssaint/Services/AutoQuit/AutoQuitSupport.swift
        Sources/Vorssaint/Services/Shelf/ShelfSupport.swift
        Sources/Vorssaint/Services/Shelf/ShelfFilePromiseTransfer.swift
        Sources/Vorssaint/Core/ShelfPromiseDeliveryStrings.swift
        Sources/Vorssaint/Services/Finder/FinderRenameSupport.swift
        Sources/Vorssaint/Services/Update/UpdateInstallerSupport.swift
        Sources/Vorssaint/Services/Update/UpdateServiceSupport.swift
        Sources/Vorssaint/Services/InstalledApps.swift
        Sources/Vorssaint/Services/LaunchAtLoginSupport.swift
        Sources/Vorssaint/UI/Settings/SettingsSearchSupport.swift
        Sources/Vorssaint/UI/Settings/SettingsSidebarSupport.swift
        Sources/Vorssaint/UI/Settings/FeatureVisibilitySupport.swift
        Sources/Vorssaint/UI/Onboarding/WhatsNewSupport.swift
        Sources/Vorssaint/UI/Settings/SettingsWindow.swift
        Sources/Vorssaint/Core/SettingsNavigationStrings.swift
        Sources/Vorssaint/App/MenuBarSpacingSupport.swift
        Sources/Vorssaint/App/MenuBarIndicatorModel.swift
        Sources/Vorssaint/App/MenuBarIndicatorSupport.swift
        Sources/Vorssaint/App/MenuBarIndicatorDrawing.swift
        Sources/Vorssaint/App/MenuBarAttachmentCache.swift
        Sources/Vorssaint/App/MenuBarAllowanceSupport.swift
        Sources/Vorssaint/App/ReopenRequestSupport.swift
        Sources/Vorssaint/App/ExternalQuitSupport.swift
        Sources/Vorssaint/App/StatusItemAnchorSupport.swift
        Sources/Vorssaint/Services/DockClick/DockClickSupport.swift
        Sources/Vorssaint/Services/Finder/CutPasteProgressSupport.swift
        Sources/Vorssaint/Services/Finder/CutPastePrivilegeSupport.swift
        Sources/Vorssaint/Services/Finder/FinderPasteImageSupport.swift
        Sources/Vorssaint/Services/MiddleClick/MiddleClickSupport.swift
        Sources/Vorssaint/Services/MouseNavigation/MouseNavigationSupport.swift
        Sources/Vorssaint/Services/MouseNavigation/MouseNavigationKeys.swift
        Sources/Vorssaint/Services/MouseButtons/MouseButtonShortcutSupport.swift
        Sources/Vorssaint/Services/MouseButtons/MouseSpacesGestureSupport.swift
        Sources/Vorssaint/Services/MouseClickDebounce/MouseClickDebounceSupport.swift
        Sources/Vorssaint/Services/MouseExceptions/MouseAppExceptionSupport.swift
        Sources/Vorssaint/Services/MouseExceptions/MouseAppExceptions.swift
        Sources/Vorssaint/Services/WindowServerSupport.swift
        Sources/Vorssaint/Services/WindowMaximizerSupport.swift
        Sources/Vorssaint/Core/MouseButtonStrings.swift
        Sources/Vorssaint/Core/MouseClickDebounceStrings.swift
        Sources/Vorssaint/Core/MouseExceptionStrings.swift
        Sources/Vorssaint/Core/ClipboardIgnoredAppsStrings.swift
        Sources/Vorssaint/Core/ClipboardRetentionStrings.swift
        Sources/Vorssaint/Core/WindowLayoutIgnoredAppsStrings.swift
        Sources/Vorssaint/Services/WindowLayout/WindowLayoutIgnoredApps.swift
        Sources/Vorssaint/Core/WindowPreviewExclusionStrings.swift
        Sources/Vorssaint/Core/WindowMaximizerExclusionStrings.swift
        Sources/Vorssaint/Core/DiskExclusionStrings.swift
        Sources/Vorssaint/Core/SwitcherAppRulesStrings.swift
        Sources/Vorssaint/Services/QuickTools/QuickToolsSupport.swift
        Sources/Vorssaint/Services/CommandBar/CommandBarSupport.swift
        Sources/Vorssaint/Services/CommandBar/CommandBarPreferences.swift
        Sources/Vorssaint/Services/CommandBar/CommandBarMath.swift
        Sources/Vorssaint/Services/CommandBar/CommandBarCurrency.swift
        Sources/Vorssaint/Services/CommandBar/CommandBarUnits.swift
        Sources/Vorssaint/Services/CommandBar/CommandBarColors.swift
        Sources/Vorssaint/Services/CommandBar/CommandBarEmoji.swift
        Sources/Vorssaint/Services/CommandBar/CommandBarLinks.swift
        Sources/Vorssaint/Services/CommandBar/CommandBarDates.swift
        Sources/Vorssaint/Services/CommandBar/CommandBarRowShortcuts.swift
        Sources/Vorssaint/Services/CommandBar/CommandBarSystemSettingsSupport.swift
        Sources/Vorssaint/Services/CommandBar/CommandBarFileSearchSupport.swift
        Sources/Vorssaint/Services/CommandBar/CommandBarQueryMemory.swift
        Sources/Vorssaint/Services/SpotlightNamesSupport.swift
        Sources/Vorssaint/Services/QuickTools/MicMuteSupport.swift
        Sources/Vorssaint/Services/QuickTools/QuickTogglesSupport.swift
        Sources/Vorssaint/Services/QuickTools/ScreenshotCapturePolicy.swift
        Sources/Vorssaint/Services/QuickTools/ScreenshotSupport.swift
        Sources/Vorssaint/Services/QuickTools/ScreenshotCanvasSupport.swift
        Sources/Vorssaint/UI/Settings/ScreenCaptureToolPicker.swift
        Sources/Vorssaint/UI/Settings/MonitorToken.swift
        Sources/Vorssaint/Services/QuickTools/ScreenshotRenderer.swift
        Sources/Vorssaint/Services/QuickTools/ScreenshotImageLayerRendering.swift
        Sources/Vorssaint/Services/QuickTools/RecentCaptureStore.swift
        Sources/Vorssaint/Services/QuickTools/ScreenshotSharingSupport.swift
        Sources/Vorssaint/Services/QuickTools/WindowActivationPolicy.swift
        Sources/Vorssaint/Services/KeyboardDebounce/KeyboardDebounceSupport.swift
        Sources/Vorssaint/Services/SuperKey/SuperKeySupport.swift
        Sources/Vorssaint/Services/SuperKey/SuperKeyMappingGuard.swift
        Sources/Vorssaint/Core/SuperKeyStrings.swift
        Sources/Vorssaint/Core/InputSourceSelection.swift
        Sources/Vorssaint/Services/SessionActivity.swift
        Sources/Vorssaint/Services/SessionActivitySupport.swift
        Sources/Vorssaint/Services/EventTimestamp.swift
        Sources/Vorssaint/Services/OwnKeyEvent.swift
        Sources/Vorssaint/Services/ScrollWheelSupport.swift
        Sources/Vorssaint/Services/HorizontalWheelScrolling.swift
        Sources/Vorssaint/Services/SmoothScrollSupport.swift
        Sources/Vorssaint/Services/MouseAcceleration/MouseAccelerationSupport.swift
        Sources/Vorssaint/Services/FocusFollowsMouse/FocusFollowsMouseSupport.swift
        Sources/Vorssaint/Services/AssistiveKeyboard.swift
        Sources/Vorssaint/Services/Switcher/SwitcherModels.swift
        Sources/Vorssaint/Services/Switcher/WindowServerCaptureQueue.swift
        Sources/Vorssaint/Services/Switcher/SwitcherSupport.swift
        Sources/Vorssaint/Services/Switcher/SpaceHopSupport.swift
        Sources/Vorssaint/Services/Switcher/WindowUseOrder.swift
        Sources/Vorssaint/Services/Metrics/MetricFormat.swift
        Sources/Vorssaint/Services/Metrics/VMStatisticsDecoder.swift
        Sources/Vorssaint/Services/KeepAwakeAutomationSupport.swift
        Sources/Vorssaint/Services/SudoersSupport.swift
        Sources/Vorssaint/Services/Metrics/BatteryTimeSupport.swift
        Sources/Vorssaint/Services/Metrics/BatteryPowerSupport.swift
        Sources/Vorssaint/Services/BoundedProcessRunner.swift
        Sources/Vorssaint/Services/DetachedProcess.swift
        Sources/Vorssaint/Services/ShellSupport.swift
        Sources/Vorssaint/Services/PortManager/PortManagerSupport.swift
        Sources/Vorssaint/Services/Metrics/NetworkProcessSupport.swift
        Sources/Vorssaint/Services/Metrics/NetworkSampler.swift
        Sources/Vorssaint/Services/Metrics/NetworkAddressService.swift
        Sources/Vorssaint/Services/Metrics/SpeedTest.swift
        Sources/Vorssaint/Services/Metrics/PeripheralBatterySampler.swift
        Sources/Vorssaint/Services/Metrics/PeripheralBatterySupport.swift
        Sources/Vorssaint/Services/Metrics/DiskSupport.swift
        Sources/Vorssaint/Services/Metrics/MonitorSamplingPolicy.swift
        Sources/Vorssaint/Services/Metrics/USBDeviceSampler.swift
        Sources/Vorssaint/Services/Metrics/CPUCoreSampler.swift
        Sources/Vorssaint/Services/Metrics/MaxCapacityProbe.swift
        Sources/Vorssaint/Services/Metrics/TemperatureSensorSelector.swift
        Sources/Vorssaint/Services/Metrics/SustainedAlertGate.swift
        Sources/Vorssaint/Services/WindowLayout/WindowLayoutSupport.swift
        Sources/Vorssaint/Services/WindowLayout/WindowStageManagerSupport.swift
        Sources/Vorssaint/Core/WindowStageManagerStrings.swift
        Sources/Vorssaint/Services/WindowLayout/WindowGestureSupport.swift
        Sources/Vorssaint/Core/WindowDirectionalStrings.swift
        Sources/Vorssaint/Core/PointerDisplayStrings.swift
        Sources/Vorssaint/Core/GraphScaleStrings.swift
        Sources/Vorssaint/Core/NotchLowBatteryStrings.swift
        Sources/Vorssaint/Services/CleaningMode/CleaningUnlockCounter.swift
        Sources/Vorssaint/Services/CleaningMode/CleaningMouseReleaseGate.swift
        Sources/Vorssaint/Services/Display/ExtraBrightnessSupport.swift
        Sources/Vorssaint/Services/Display/BrightnessSupport.swift
        Sources/Vorssaint/Services/Display/LidDimmingSupport.swift
        Sources/Vorssaint/Services/Cleaner/CleanerSupport.swift
        Sources/Vorssaint/Services/Cleaner/CleanerPolicy.swift
        Sources/Vorssaint/Services/Cleaner/CleanerSchedule.swift
        Sources/Vorssaint/Services/Uninstall/UninstallerSupport.swift
        Sources/Vorssaint/Services/ManagedDownloads/WhatsAppDownloadSupport.swift
        Sources/Vorssaint/Core/SecureInputSupport.swift
        # LUSKO: the pure half of the adapter and the whole config layer. These
        # are REAL shipped sources, not copies: `Core/FeatureCatalog.swift`
        # above is already in this list, and its `default:` arms call straight
        # into LuskoRegistry, so the test binary exercises the shipped path.
        # `Lusko/Bridge/*` is deliberately NOT here — it is SwiftUI, and a test
        # binary that linked it would drag the whole UI in. What the bridge
        # answers is checked by `--config-validate` in the real app instead.
        Sources/Vorssaint/Lusko/*.swift
        Sources/Vorssaint/Lusko/Config/*.swift
        # LUSKO: WP-C. `Features/WebPortal/Surface/` is excluded by the glob on
        # purpose — it holds the LuskoSettingsSurface conformance, which needs
        # Lusko/Bridge, which is not in this list. That exclusion is what makes
        # the `--config-validate` check of the settings claim meaningful.
        Sources/Vorssaint/Lusko/Features/*/*.swift
        # LUSKO: the Cleaner window's store (Foundation + Combine only).
        Sources/Vorssaint/Lusko/Features/Cleanup/Live/LuskoCleanerStore.swift
        # LUSKO: what stands under the Cleaner window's screens: words, numbers, colours, where the person is.
        Sources/Vorssaint/Lusko/Features/Cleanup/Surface/Cleaner/LuskoCleanerStrings.swift
        Sources/Vorssaint/Lusko/Features/Cleanup/Surface/Cleaner/LuskoCleanerStrings+Languages.swift
        Sources/Vorssaint/Lusko/Features/Cleanup/Surface/Cleaner/LuskoCleanerText.swift
        Sources/Vorssaint/Lusko/Features/Cleanup/Surface/Cleaner/LuskoCleanerFacts.swift
        Sources/Vorssaint/Lusko/Features/Cleanup/Surface/Cleaner/LuskoCleanerNav.swift
        Sources/Vorssaint/Lusko/Features/Cleanup/Surface/Cleaner/LuskoCleanerShades.swift
        Sources/Vorssaint/Lusko/Features/Cleanup/Surface/Cleaner/LuskoCleanerSettings.swift
        Sources/Vorssaint/Lusko/Features/Cleanup/Surface/Cleaner/LuskoCleanerJobWords.swift
        Sources/Vorssaint/Lusko/Features/Cleanup/Surface/CleanerJobs/LuskoCleanerNewJobStrings.swift
        Sources/Vorssaint/Lusko/Features/Cleanup/Surface/CleanerJobs/LuskoCleanerNewJobWords.swift
        # LUSKO: the Raycast install runner (Foundation + Combine only) so its staleness check runs on real files.
        Sources/Vorssaint/Lusko/Features/Float/Live/LuskoRaycastInstaller.swift
        # LUSKO: Share Files' integration check drives the real supervisor and rc socket (Foundation only).
        Sources/Vorssaint/Lusko/Features/CloudMount/Live/LuskoRcloneSupervisor.swift
        Sources/Vorssaint/Lusko/Features/CloudMount/Live/LuskoUnixSocketTransport.swift
        Sources/Vorssaint/Lusko/Features/CloudMount/Live/LuskoProcessInspector.swift
        Sources/Vorssaint/Lusko/Features/CloudMount/Live/LuskoCloudStateStore.swift
        # LUSKO: the running side of the PDF pages, so the Converter's tests drive a real drop during a real save.
        Sources/Vorssaint/Lusko/Features/Convert/Live/LuskoConvertPDFDesk.swift
        Tests/*.swift
        build/generated-tests/*.swift
    )
    TEST_OUTPUT_FILE_MAP="$TEST_OBJECT_DIR/output-file-map.json"
    write_swift_output_file_map "$TEST_OUTPUT_FILE_MAP" "$TEST_OBJECT_DIR" "${TEST_SOURCES[@]}"
    build_sealedbox || exit 1
    echo "▸ Building & running tests against $(basename "$SDK")…"
    swiftc -Onone -incremental -enable-batch-mode -j "$(sysctl -n hw.logicalcpu)" \
        -module-name VorssaintTests -output-file-map "$TEST_OUTPUT_FILE_MAP" \
        -target "$TARGET" -sdk "$SDK" "${SDK_COMPAT_FLAGS[@]}" \
        "${VM_STATISTICS_COMPAT_FLAGS[@]}" "${SEALEDBOX_FLAGS[@]}" "${TEST_SOURCES[@]}" "${SEALEDBOX_OBJECTS[@]}" -o build/metrics-tests
    test_status=0
    ./build/metrics-tests "${TEST_ARGS[@]}" || test_status=$?
    if (( ${#TEST_ARGS} == 0 )); then
        ./Tests/PreferenceCleanupTests.sh || test_status=1
        ./Tests/UninstallSpacesTests.sh || test_status=1
        ./Tests/UninstallScriptTests.sh || test_status=1  # LUSKO: Tools/uninstall.sh target selection and removal, every system command stubbed
        ./Tests/DeveloperInstallIsolationTests.sh || test_status=1
        ./Tests/LuskoRcloneHelperTests.sh || test_status=1  # LUSKO: WP-H H0
        ./Tests/LuskoDownloaderHelperTests.sh || test_status=1  # LUSKO: WP-I D0 packaging checks
        ./Tests/LuskoJSSandboxTests.sh || test_status=1  # LUSKO: the sandbox around qjs
        ./Tests/LuskoFanSigningTests.sh || test_status=1  # LUSKO: who the root fan helper accepts
        [[ ! -x ./Tests/LuskoReleaseGuardTests.sh ]] || ./Tests/LuskoReleaseGuardTests.sh || test_status=1  # LUSKO: release guards (required helpers, live-zip regression, vendor markers)
        ./Tests/LuskoRaycastModulesTests.sh || test_status=1  # LUSKO: Raycast per-module commands vs the app's module addresses
        [[ ! -x ./Tests/LuskoChangelogReleaseTests.sh ]] || ./Tests/LuskoChangelogReleaseTests.sh || test_status=1  # LUSKO: What's New, the release's changelog step
    fi
    discard_test_preferences || test_status=1
    exit $test_status
fi

# LUSKO: WP-G G1b. The MEGA SDK is linked into the APP binary only; the unit-test binary above never sees it
# (docs/lusko/WPG-SHOTTR.md §5.3.4). Without the SDK slice the app still builds, `LUSKO_MEGA_SDK` stays undefined
# and the MEGA destination says "This build does not include MEGA". `LUSKO_MEGA=0` forces that build.
MEGA_SDK_FLAGS=()
MEGA_SDK_DIR="Vendor/build-macos"
if [[ "${LUSKO_MEGA:-1}" == "1" ]]; then
    [[ -f "$MEGA_SDK_DIR/.complete" ]] || ./Tools/build-mega-sdk-macos.sh --cached-only >/dev/null 2>&1 || true
    if [[ -f "$MEGA_SDK_DIR/.complete" ]]; then
        MEGA_SDK_FLAGS=(-I "$MEGA_SDK_DIR/modules" -D LUSKO_MEGA_SDK
            -Xlinker -dead_strip -L "$MEGA_SDK_DIR/lib" -lmegabindings -lSDKlib -lmegathirdparty
            -Xlinker -ObjC  # WP-H M2: MEGASdk+LuskoWebDav's category lives in libmegabindings.a; without -ObjC nothing pulls it in
            -Xcc -DENABLE_CHAT -Xcc -DHAVE_LIBUV  # WP-H M2: the httpServer API is declared only under these; must match the SDK build
            -lc++ -lz -lsqlite3 -lresolv
            -framework Security -framework SystemConfiguration -framework CFNetwork -framework CoreServices
            -framework ImageIO -framework UniformTypeIdentifiers -framework AVFoundation
            -framework QuickLookThumbnailing -framework CoreGraphics -framework Network)
        echo "▸ MEGA SDK: linked ($(sed -n 's/^sdk_describe=//p' "$MEGA_SDK_DIR/BUILD-INFO.txt" 2>/dev/null))"
    else
        echo "▸ MEGA SDK: not built, the app will say it lacks MEGA (Tools/build-mega-sdk-macos.sh builds it)"
    fi
fi

build_sealedbox || exit 1  # LUSKO: report sender sealed box
echo "▸ Compiling ($BUILD_CONFIGURATION) against $(basename "$SDK")…"
# LUSKO: the fan helper and the app trust each other as signed by this build's own team.
FAN_APP_ID="$APP_BUNDLE_ID"
(( DEV )) || FAN_APP_ID="$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" Resources/Info.plist)"
FAN_SIGNING_SOURCE="build/objects/generated/FanControlSigning.swift"  # under objects/: the rest of build/ is cleared below
FAN_DEVID="$(developer_id_identity)"
[[ -z "$FAN_DEVID" || ! -x ./Tools/lusko-signing-keychain.sh ]] || ./Tools/lusko-signing-keychain.sh
./Tools/lusko-fan-signing.sh "$FAN_SIGNING_SOURCE" "$FAN_APP_ID" "$FAN_HELPER_ID" "$FAN_DEVID"
APP_SOURCES=(Sources/Vorssaint/**/*.swift)
APP_SOURCES=("${(@)APP_SOURCES:#Sources/Vorssaint/Services/FanControl/FanControlSigning.swift}" "$FAN_SIGNING_SOURCE")
if (( ! DEV )); then
    # A release starts from an empty build directory, so nothing an earlier
    # build left behind (an old icon catalog, a staged bundle) can reach it.
    # Only the compiler's incremental records stay: they rebuild whatever
    # changed since, and a fresh checkout has none.
    find build -mindepth 1 -maxdepth 1 ! -name objects -exec rm -rf {} + 2>/dev/null || true
fi
APP_OBJECT_DIR="build/objects/$EXECUTABLE"
mkdir -p build "$APP_OBJECT_DIR"
APP_OUTPUT_FILE_MAP="$APP_OBJECT_DIR/output-file-map.json"
write_swift_output_file_map "$APP_OUTPUT_FILE_MAP" "$APP_OBJECT_DIR" "${APP_SOURCES[@]}"
# Without -j the driver compiles one file at a time, and without batch mode
# each file's compiler parses the whole module again: a clean release took a
# quarter of an hour. Batches share that work and run on every core, and the
# optimization stays per file, as before.
swiftc "${APP_OPTIMIZATION_FLAGS[@]}" -incremental -enable-batch-mode -j "$(sysctl -n hw.logicalcpu)" \
    -output-file-map "$APP_OUTPUT_FILE_MAP" \
    -target "$TARGET" -sdk "$SDK" "${SDK_COMPAT_FLAGS[@]}" "${VM_STATISTICS_COMPAT_FLAGS[@]}" "${HID_EVENT_SYSTEM_FLAGS[@]}" "${SEALEDBOX_FLAGS[@]}" \
    "${BUILD_VARIANT_FLAGS[@]}" "${MEGA_SDK_FLAGS[@]}" \
    "${APP_SOURCES[@]}" "${SEALEDBOX_OBJECTS[@]}" -o "build/$EXECUTABLE"

# LUSKO: the app must resolve SQLite from macOS, never from a copy linked into the executable. A vendored copy
# (libmegathirdparty.a once carried one) beats the system dylib, has no FTS5, and the Organizer index then dies
# with "no such module: fts5" - something the unit-test binary can never show, since it does not link the SDK.
if nm -m "build/$EXECUTABLE" 2>/dev/null | grep -qE '\(__TEXT,__text\) external _sqlite3_open_v2$'; then
    echo "error: build/$EXECUTABLE defines sqlite3_open_v2 itself (a vendored SQLite is linked in); the app must use the system libsqlite3." >&2
    exit 1
fi

# LUSKO: strip local symbols from the release executable BEFORE it is staged and signed (355k symbols were ~70 MB of
# the 160 MB update zip, and a slow connection could not finish that download). The unstripped link stays in
# build/Lusko.unstripped for symbolicating crash reports. Stripping after codesign would invalidate the signature.
if (( ! DEV )); then
    cp "build/$EXECUTABLE" "build/$EXECUTABLE.unstripped"
    /usr/bin/strip -x "build/$EXECUTABLE"
    echo "▸ Stripped build/$EXECUTABLE ($(stat -f%z "build/$EXECUTABLE.unstripped") -> $(stat -f%z "build/$EXECUTABLE") bytes)"
fi

echo "▸ Compiling protected fan helper…"
swiftc -O -target "$TARGET" -sdk "$SDK" "${SDK_COMPAT_FLAGS[@]}" "${BUILD_VARIANT_FLAGS[@]}" \
    Sources/Vorssaint/Services/FanControl/FanControlSupport.swift \
    "$FAN_SIGNING_SOURCE" \
    Sources/Vorssaint/Services/FanControl/FanControlXPC.swift \
    Sources/Vorssaint/Services/SystemMonitor/SMCClient.swift \
    Sources/Vorssaint/Services/Metrics/TemperatureSensorSelector.swift \
    Sources/Vorssaint/Services/FanControl/FanControlHardware.swift \
    Sources/FanControlHelper/main.swift \
    -o "build/$FAN_HELPER_ID"
"build/$FAN_HELPER_ID" --selftest

echo "▸ Compiling Now Playing adapter…"
swiftc -O -target "$TARGET" -sdk "$SDK" "${SDK_COMPAT_FLAGS[@]}" -emit-library \
    -module-name VorssaintNowPlaying \
    Sources/NowPlayingAdapter/NowPlayingAdapter.swift \
    Sources/NowPlayingAdapter/NowPlayingQueue.swift \
    Sources/NowPlayingAdapter/NowPlayingSelection.swift \
    Sources/Vorssaint/Services/Notch/NotchPlaybackSource.swift \
    Sources/Vorssaint/Services/Notch/NotchPlaybackCommand.swift \
    -o "build/$NOW_PLAYING_ADAPTER"

echo "▸ Generating app icon…"
# Use the same pinned SDK as the app build: the default MacOSX.sdk may be 27,
# whose Command Line Tools copy is missing Foundation headers MakeIcon needs.
swift -sdk "$SDK" Tools/MakeIcon.swift build/AppIcon.iconset
xattr -c -r build/AppIcon.iconset build/AppIcon.icns build/MenuBarIcon.png build/MenuBarIcon@2x.png build/BrandMark.png 2>/dev/null || true
ACTOOL_BIN="$(xcrun --find actool 2>/dev/null || true)"
ICON_TMP="$(mktemp -d)"
ADAPTIVE_SKIP=""
if [[ -z "$ACTOOL_BIN" ]]; then
    ADAPTIVE_SKIP="actool not found (adaptive icons need Xcode 26+)"
else
    echo "▸ Compiling adaptive icon catalog…"
    # actool crashes on File Provider-synced paths, so compile a local copy.
    ditto "Resources/LuskoBrand/AppIcon.icon" "$ICON_TMP/AppIcon.icon"
    # Xcode 27 beta actool requires the --compile target directory to already exist.
    mkdir -p "$ICON_TMP/catalog"
    if "$ACTOOL_BIN" "$ICON_TMP/AppIcon.icon" \
            --compile "$ICON_TMP/catalog" \
            --app-icon AppIcon \
            --platform macosx \
            --target-device mac \
            --minimum-deployment-target 14.0 \
            --enable-on-demand-resources NO \
            --output-partial-info-plist "$ICON_TMP/partial-info.plist" \
            >"$ICON_TMP/actool.log" 2>&1 && [[ -s "$ICON_TMP/catalog/Assets.car" ]]; then
        mv "$ICON_TMP/catalog/Assets.car" build/Assets.car
    else
        ADAPTIVE_SKIP="actool could not compile the catalog"
    fi
fi
if [[ -n "$ADAPTIVE_SKIP" ]]; then
    cp "$ICON_TMP/actool.log" build/actool-failure.log 2>/dev/null || true
    echo "  adaptive icon skipped: $ADAPTIVE_SKIP (Dock falls back to AppIcon.icns)"
fi
echo "▸ Assembling and signing bundle…"
STAGE_TMP="$(mktemp -d)"
STAGE="$STAGE_TMP/$APP_NAME.app"
mkdir -p "$STAGE/Contents/MacOS" "$STAGE/Contents/Resources" \
    "$STAGE/Contents/Library/LaunchDaemons" "$STAGE/Contents/Library/LaunchServices"
cp "build/$EXECUTABLE" "$STAGE/Contents/MacOS/$EXECUTABLE"
cp "build/$FAN_HELPER_ID" "$STAGE/Contents/Library/LaunchServices/$FAN_HELPER_ID"
mkdir -p "$STAGE/Contents/Frameworks"
cp "build/$NOW_PLAYING_ADAPTER" "$STAGE/Contents/Frameworks/$NOW_PLAYING_ADAPTER"
cp Resources/now-playing.pl "$STAGE/Contents/Resources/now-playing.pl"
cp Resources/agent-prices.json "$STAGE/Contents/Resources/agent-prices.json"
cp Resources/com.vorssaint.utils.fan-control.plist \
    "$STAGE/Contents/Library/LaunchDaemons/$FAN_HELPER_ID.plist"
cp Resources/Info.plist "$STAGE/Contents/Info.plist"
# LUSKO: monotonic build number for the update check (docs/lusko/UPDATE.md). The marketing version stays 3.4.1
# across builds, so CFBundleVersion carries the commit count; fail rather than ship a guess.
LUSKO_BUILD_NUMBER="$(git rev-list --count HEAD 2>/dev/null || true)"
[[ "$LUSKO_BUILD_NUMBER" == <1-> ]] || { echo "✗ cannot stamp CFBundleVersion: commit count gave '$LUSKO_BUILD_NUMBER'" >&2; exit 1; }
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $LUSKO_BUILD_NUMBER" "$STAGE/Contents/Info.plist"  # LUSKO: build number
# LUSKO: the report sender's build-time settings (Sources/.../Features/Report/ReportSender.swift). None lives in source.
# They are taken from the environment and written only into this built bundle's Info.plist:
#   LUSKO_REPORT_ENDPOINT    https URL of the report intake
#   LUSKO_REPORT_PUBLIC_KEY  base64 of the intake's 32-byte public key
#   LUSKO_REPORT_KEY_ID      integer ID of that key
#   LUSKO_REPORT_HMAC        64 hex characters; a scanner filter, not authentication, so not a secret (CONTRACT.md "Upload")
# All four are needed. A build without them has reporting switched off (the report window says so and sends nothing);
# --with-reports makes a missing or invalid setting fatal instead.
REPORT_VARS_SET=0
for v in LUSKO_REPORT_ENDPOINT LUSKO_REPORT_PUBLIC_KEY LUSKO_REPORT_KEY_ID LUSKO_REPORT_HMAC; do
    [[ -n "${(P)v:-}" ]] && REPORT_VARS_SET=$((REPORT_VARS_SET + 1))
done
if (( REPORT_VARS_SET == 4 )); then
    [[ "$LUSKO_REPORT_HMAC" =~ ^[0-9a-fA-F]{64}$ ]] || { echo "✗ LUSKO_REPORT_HMAC must be 64 hex characters" >&2; exit 1; }
    [[ "$LUSKO_REPORT_ENDPOINT" == https://* ]] || { echo "✗ LUSKO_REPORT_ENDPOINT must be an https URL" >&2; exit 1; }
    [[ "$LUSKO_REPORT_KEY_ID" =~ ^[0-9]+$ ]] || { echo "✗ LUSKO_REPORT_KEY_ID must be an integer" >&2; exit 1; }
    /usr/libexec/PlistBuddy \
        -c "Add :MixerReportSigningKey string $LUSKO_REPORT_HMAC" \
        -c "Add :MixerReportEndpoint string $LUSKO_REPORT_ENDPOINT" \
        -c "Add :MixerReportPublicKey string $LUSKO_REPORT_PUBLIC_KEY" \
        -c "Add :MixerReportKeyID string $LUSKO_REPORT_KEY_ID" "$STAGE/Contents/Info.plist"
    echo "  report sender: configured (endpoint, keys stamped into this bundle)"
elif (( WITH_REPORTS )); then
    echo "✗ --with-reports: set LUSKO_REPORT_ENDPOINT, LUSKO_REPORT_PUBLIC_KEY, LUSKO_REPORT_KEY_ID and LUSKO_REPORT_HMAC" >&2; exit 1
else
    echo "  report sender: not configured, this build cannot send reports"
fi
cp CHANGELOG.md "$STAGE/Contents/Resources/CHANGELOG.md"
# LUSKO: the GPL, and the notice clauses of the other licences, require the texts to travel with the app, not only with the source.
mkdir -p "$STAGE/Contents/Resources/Licenses"
cp LICENSE NOTICE "$STAGE/Contents/Resources/Licenses/"
cp LICENSES/*.txt "$STAGE/Contents/Resources/Licenses/"
# LUSKO: Lusko's own release notes for What's New (docs/lusko/WHATS-NEW.md). Only bundled here; entries are
# collated into it by Tools/lusko-release.sh, never by a build (dev builds and tests run this script too).
cp changelog.json "$STAGE/Contents/Resources/changelog.json"
for lproj in Resources/*.lproj(N); do
    cp -R "$lproj" "$STAGE/Contents/Resources/"
done
./Tools/lusko-brand-bundle.sh "$STAGE"  # LUSKO: permission prompt texts say Lusko, docs/lusko/BRANDING.md
(( ${#MEGA_SDK_FLAGS} )) && ./Tools/lusko-mega-licenses.sh "$MEGA_SDK_DIR" "$STAGE"  # LUSKO: WP-G G1b, SDK notices must ship with the binary
if (( DEV )); then
    # A distinct identity so the Developer build installs and runs next to the
    # official app, with its own permissions, preferences and login item.
    /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $APP_BUNDLE_ID" "$STAGE/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleName $APP_NAME" "$STAGE/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName $APP_NAME" "$STAGE/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleExecutable $EXECUTABLE" "$STAGE/Contents/Info.plist"
    FAN_PLIST="$STAGE/Contents/Library/LaunchDaemons/$FAN_HELPER_ID.plist"
    /usr/libexec/PlistBuddy -c "Set :Label $FAN_HELPER_ID" "$FAN_PLIST"
    /usr/libexec/PlistBuddy -c "Set :BundleProgram Contents/Library/LaunchServices/$FAN_HELPER_ID" "$FAN_PLIST"
    /usr/libexec/PlistBuddy -c "Delete :MachServices:com.vorssaint.utils.fan-control" "$FAN_PLIST"
    /usr/libexec/PlistBuddy -c "Add :MachServices:$FAN_HELPER_ID bool true" "$FAN_PLIST"
    # Stamp the source commit + build time so the running dev app shows (in About)
    # exactly which code it was compiled from. Lets you verify it matches HEAD before
    # testing, instead of unknowingly running a stale build. Dev-only; never shipped.
    SHA="$(git rev-parse --short HEAD 2>/dev/null || echo unknown)"
    [[ -n "$(git status --porcelain 2>/dev/null)" ]] && SHA="$SHA-dirty"
    /usr/libexec/PlistBuddy -c "Add :VorssaintBuildCommit string '$SHA · $(date '+%Y-%m-%d %H:%M')'" "$STAGE/Contents/Info.plist"
    echo "  stamped dev build: $SHA"
fi
FAN_HELPER_VERSION="$(
    export LC_ALL=C
    /usr/bin/shasum -a 256 \
        "$STAGE/Contents/Library/LaunchServices/$FAN_HELPER_ID" \
        "$STAGE/Contents/Library/LaunchDaemons/$FAN_HELPER_ID.plist" \
        | /usr/bin/awk '{print $1}' | /usr/bin/shasum -a 256 \
        | /usr/bin/awk '{print $1}'
)"
/usr/libexec/PlistBuddy -c "Add :VorssaintFanControlHelperVersion string '$FAN_HELPER_VERSION'" \
    "$STAGE/Contents/Info.plist"
printf 'APPL????' > "$STAGE/Contents/PkgInfo"
cp build/AppIcon.icns "$STAGE/Contents/Resources/AppIcon.icns"
cp build/MenuBarIcon.png build/MenuBarIcon@2x.png build/BrandMark.png "$STAGE/Contents/Resources/"
if [[ -f build/Assets.car ]]; then
    cp build/Assets.car "$STAGE/Contents/Resources/Assets.car"
fi
if [[ -d Resources/Gifs ]]; then
    mkdir -p "$STAGE/Contents/Resources/Gifs"
    cp Resources/Gifs/*.gif "$STAGE/Contents/Resources/Gifs/"
fi
if ! cmp -s Resources/Gifs/highlights-notch.gif "$STAGE/Contents/Resources/Gifs/highlights-notch.gif"; then
    echo "Dynamic Island tour GIF is missing or differs from the bundled copy" >&2
    exit 1
fi
if [[ -d Resources/Images ]]; then
    mkdir -p "$STAGE/Contents/Resources/Images"
    cp Resources/Images/* "$STAGE/Contents/Resources/Images/"
fi
# LUSKO: JotCalc, built from the pinned commit and committed as files (Tools/lusko-jotcalc-vendor.sh); no npm here.
ditto --noextattr --noqtn Resources/JotCalc "$STAGE/Contents/Resources/JotCalc"
mkdir -p "$STAGE/Contents/Resources/NetworkAnalyzer"  # LUSKO: the Network Analyzer's offline city, ASN and map tables, and their notices
cp Resources/NetworkAnalyzer/* "$STAGE/Contents/Resources/NetworkAnalyzer/"
xattr -c -r "$STAGE" 2>/dev/null || true

# Signing, in order of preference:
#   1. Developer ID Application — the real, Apple-issued identity used for
#      notarized releases. Signed with the hardened runtime (required for
#      notarization), the app's entitlements and a secure timestamp. Gives a
#      stable, team-based designated requirement, so permissions persist across
#      updates AND Gatekeeper shows no "unverified developer" warning.
#   2. $LUSKO_SIGNING_IDENTITY ("Vorssaint Utils Signing" by default) — the legacy stable self-signed identity, kept
#      as a fallback so contributors without a Developer ID still get a constant
#      designated requirement across their local builds.
#   3. Ad-hoc — fresh clone with no identity at all.
DEVID="$(developer_id_identity)"
if [[ -z "$DEVID" ]] && ! legacy_identity_installed; then
    echo "▸ No signing identity found (set LUSKO_SIGNING_KEYCHAIN / LUSKO_SIGNING_IDENTITY to use yours): signing ad-hoc, which is fine for local use."
fi
[[ -z "$DEVID" || ! -x ./Tools/lusko-signing-keychain.sh ]] || ./Tools/lusko-signing-keychain.sh  # LUSKO: find-identity lists a locked keychain's identities, then codesign fails
codesign_app() {
    local target="$1"
    if [[ -n "$DEVID" ]]; then
        codesign_with_timestamp_retry --force --strip-disallowed-xattrs --options runtime --timestamp \
            --entitlements "$ENTITLEMENTS" --sign "$DEVID" "$target"
    elif legacy_identity_installed; then
        codesign --force --strip-disallowed-xattrs --sign "$LEGACY_IDENTITY" "$target"
    else
        codesign --force --strip-disallowed-xattrs --sign - "$target"
    fi
}

codesign_fan_helper() {
    local target="$1"
    if [[ -n "$DEVID" ]]; then
        codesign_with_timestamp_retry --force --strip-disallowed-xattrs --options runtime --timestamp \
            --identifier "$FAN_HELPER_ID" --sign "$DEVID" "$target"
    elif legacy_identity_installed; then
        codesign --force --strip-disallowed-xattrs --identifier "$FAN_HELPER_ID" \
            --sign "$LEGACY_IDENTITY" "$target"
    else
        codesign --force --strip-disallowed-xattrs --identifier "$FAN_HELPER_ID" --sign - "$target"
    fi
}

codesign_now_playing_adapter() {
    local target="$1"
    if [[ -n "$DEVID" ]]; then
        codesign_with_timestamp_retry --force --strip-disallowed-xattrs --options runtime --timestamp \
            --identifier "$NOW_PLAYING_ADAPTER_ID" --sign "$DEVID" "$target"
    elif legacy_identity_installed; then
        codesign --force --strip-disallowed-xattrs --identifier "$NOW_PLAYING_ADAPTER_ID" \
            --sign "$LEGACY_IDENTITY" "$target"
    else
        codesign --force --strip-disallowed-xattrs --identifier "$NOW_PLAYING_ADAPTER_ID" --sign - "$target"
    fi
}

sign_bundle() {
    local bundle="$1"
    local executable="$bundle/Contents/MacOS/$EXECUTABLE"
    local helper="$bundle/Contents/Library/LaunchServices/$FAN_HELPER_ID"
    local adapter="$bundle/Contents/Frameworks/$NOW_PLAYING_ADAPTER"

    if [[ -n "$DEVID" ]]; then
        echo "  signing with Developer ID (hardened runtime): $DEVID"
    elif legacy_identity_installed; then
        echo "  signing with legacy self-signed identity: $LEGACY_IDENTITY"
    else
        echo "  signing ad-hoc (no identity installed — run Tools/setup-signing.sh)"
    fi
    (( NO_RCLONE )) || ./Tools/lusko-rclone-helper.sh stage-sign "$bundle" "$DEVID" "$LEGACY_IDENTITY"  # LUSKO: WP-H H0, stage + sign Contents/Helpers/lusko-rclone; no-op with a warning when not built
    ./Tools/lusko-e2fs-helper.sh stage-sign "$bundle" "$DEVID" "$LEGACY_IDENTITY"  # LUSKO: I8.0 (I8.4: BEFORE lusko-flash, which pins these exact bytes), stage + sign Contents/Helpers/e2fs/{e2fsck,resize2fs}; no-op with a warning when not built
    ./Tools/lusko-flash-helper.sh stage-sign "$bundle" "$DEVID" "$LEGACY_IDENTITY"  # LUSKO: WP-I, build + stage + sign Contents/Helpers/lusko-flash
    ./Tools/lusko-downloader-helper.sh stage-sign "$bundle" "$DEVID" "$LEGACY_IDENTITY"  # LUSKO: WP-I D0, stage + sign Contents/Helpers/{yt-dlp,ffmpeg,ffprobe,qjs,lusko-js}; no-op with a warning when not fetched
    ./Tools/lusko-writer-helper.sh stage-sign "$bundle" "$DEVID" "$LEGACY_IDENTITY"  # LUSKO: WP-W WPW-2, stage + sign Contents/Helpers/lusko-llm (the Writer language engine); no-op with a warning when not built
    [[ -f "$helper" ]] && codesign_fan_helper "$helper"
    [[ -f "$adapter" ]] && codesign_now_playing_adapter "$adapter"
    codesign_app "$bundle"

    # If local filesystem metadata invalidates the first signature, sign once
    # more. The installed Developer bundle is signed again after the final copy.
    if ! codesign --verify --deep --strict "$bundle" >/dev/null 2>&1; then
        echo "  re-signing after filesystem metadata settled"
        xattr -c -r "$bundle" 2>/dev/null || true
        [[ -f "$helper" ]] && codesign_fan_helper "$helper"
        [[ -f "$adapter" ]] && codesign_now_playing_adapter "$adapter"
        codesign_app "$bundle"
    fi
    [[ -f "$executable" ]] && codesign --verify --strict "$executable"
    [[ -f "$helper" ]] && codesign --verify --strict "$helper"
    [[ -f "$adapter" ]] && codesign --verify --strict "$adapter"
    codesign --verify --deep --strict "$bundle"
}

sign_installed_bundle() {
    local bundle="$1"
    wait_for_install_metadata "$bundle"
    sign_bundle "$bundle"
}

sign_bundle "$STAGE"

# LUSKO: fail the build if the signed pair would not accept each other.
if [[ -n "$DEVID" ]]; then
    FAN_HELPER="$STAGE/Contents/Library/LaunchServices/$FAN_HELPER_ID"
    FAN_REQUIREMENTS=("${(@f)$("$FAN_HELPER" --print-requirements)}")
    codesign --verify -R="$FAN_REQUIREMENTS[1]" "$STAGE"
    codesign --verify -R="$FAN_REQUIREMENTS[2]" "$FAN_HELPER"
    echo "  fan helper and app satisfy each other's requirement"
fi

process_is_running() {
    local proc="$1"
    if (( ${#proc} > 15 )); then
        pgrep -f "/Contents/MacOS/$proc" >/dev/null 2>&1
    else
        pgrep -x "$proc" >/dev/null 2>&1
    fi
}

stop_process() {
    local proc="$1"
    if (( ${#proc} > 15 )); then
        pkill -f "/Contents/MacOS/$proc" 2>/dev/null || true
    else
        pkill -x "$proc" 2>/dev/null || true
    fi
    for _ in {1..50}; do
        if ! process_is_running "$proc"; then
            return 0
        fi
        sleep 0.1
    done
    echo "✗ $proc is still running — quit it and retry" >&2
    return 1
}

wait_for_install_metadata() {
    local bundle="$1"
    local missing
    for _ in {1..50}; do
        missing=0
        while IFS= read -r file; do
            if ! xattr -p com.apple.provenance "$file" >/dev/null 2>&1; then
                missing=1
                break
            fi
        done < <(find "$bundle/Contents" -type f ! -path "*/_CodeSignature/*")
        if (( missing == 0 )); then
            return 0
        fi
        sleep 0.1
    done
}

# Installed development builds only need the copy in /Applications. Retaining
# another app in each checkout pollutes application search with stale builds.
# LUSKO: LUSKO_STAGE_DIR=<folder> stages a dev build there and leaves build/stage.noindex alone (a build somebody is running from stays put).
if (( DEV )) && [[ -z "${LUSKO_STAGE_DIR:-}" ]]; then
    for old_bundle in "build/stage/$APP_NAME.app" "build/stage.noindex/$APP_NAME.app"; do
        if [[ -d "$old_bundle" ]]; then
            /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
                -u "$PWD/$old_bundle" >/dev/null 2>&1 || true
            rm -rf "$old_bundle"
        fi
    done
fi

if (( !DEV || !INSTALL )); then
    STAGE_DIRECTORY="build/stage"
    (( DEV )) && STAGE_DIRECTORY="${LUSKO_STAGE_DIR:-build/stage.noindex}"
    mkdir -p "$STAGE_DIRECTORY"
    BUILD_STAGE="$STAGE_DIRECTORY/$APP_NAME.app"
    rm -rf "$BUILD_STAGE"
    ditto --noextattr --noqtn "$STAGE" "$BUILD_STAGE"
    xattr -c -r "$BUILD_STAGE" 2>/dev/null || true
    if ! codesign --verify --deep --strict "$BUILD_STAGE" >/dev/null 2>&1; then
        if xattr -lr "$BUILD_STAGE" 2>/dev/null | grep -Eq 'com\.apple\.(FinderInfo|ResourceFork|provenance|fileprovider)'; then
            echo "  staging copy has local filesystem metadata; temp bundle was verified"
        else
            codesign --verify --deep --strict "$BUILD_STAGE"
        fi
    fi
    echo "✓ Bundle ready: $BUILD_STAGE"
fi

if (( INSTALL )); then
    echo "▸ Installing into /Applications…"
    stop_process "$EXECUTABLE"
    # Only an official install replaces the pre-rename official apps. The
    # Developer variant must coexist with them just as it does with Vorssaint.
    if (( ! DEV )); then
        for legacy in "Vorss:Vorss" "Vorssaint Utils:VorssaintUtils"; do
            name="${legacy%%:*}"; proc="${legacy##*:}"
            if [[ -d "/Applications/$name.app" ]]; then
                stop_process "$proc"
                rm -rf "/Applications/$name.app"
                echo "  (legacy $name.app removed)"
            fi
        done
    fi
    INSTALL_DEST="/Applications/$APP_NAME.app"
    rm -rf "$INSTALL_DEST"
    ditto --noextattr --noqtn "$STAGE" "$INSTALL_DEST"
    sign_installed_bundle "$INSTALL_DEST"
    echo "✓ Installed: $INSTALL_DEST"
fi
