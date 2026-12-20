#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Vorssaint

# Runs Tools/uninstall.sh against a throwaway home, applications folder and
# sudoers folder. Every command that could reach the real system (defaults,
# tccutil, security, launchctl, osascript, pkill, pmset) is a stub that only
# writes down how it was called, so nothing here changes the machine it runs on.
set -uo pipefail
cd "$(dirname "$0")/.."
script="$PWD/Tools/uninstall.sh"

root="$(mktemp -d "${TMPDIR:-/tmp}/uninstall-script-tests.XXXXXX")"
trap 'rm -rf "$root"' EXIT
failures=0
fail() { print -u2 "FAIL: $*"; failures=$((failures + 1)); }

stubs="$root/bin"
calls="$root/calls.log"
mkdir -p "$stubs"
for name in tccutil security osascript pkill; do
    printf '#!/bin/sh\necho "%s $*" >> "%s"\nexit 1\n' "$name" "$calls" > "$stubs/$name"
done
# launchctl answers "no such service"; defaults reads fail, exports are empty.
printf '#!/bin/sh\necho "launchctl $*" >> "%s"\nexit 113\n' "$calls" > "$stubs/launchctl"
cat > "$stubs/defaults" <<STUB
#!/bin/sh
echo "defaults \$*" >> "$calls"
if [ "\$1" = export ]; then
    echo '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict/></plist>'
    exit 0
fi
exit 1
STUB
printf '#!/bin/sh\necho "pmset $*" >> "%s"\necho " SleepDisabled 0"\n' "$calls" > "$stubs/pmset"
chmod +x "$stubs"/*

# One fixture home: Lusko, Mixer and Vorssaint state, plus neighbours that must
# never be touched.
fixture() {
    rm -rf "$root/home" "$root/apps" "$root/sudoers" "$root/tmp"
    local lib="$root/home/Library"
    mkdir -p "$root/apps" "$root/sudoers" "$root/tmp/VorssaintShelf" "$lib/Preferences/ByHost"
    local app
    for app in Lusko.app "Lusko (Developer).app" Mixer.app "Mixer (Developer).app" Vorssaint.app \
               "Vorssaint Utils.app" Other.app "Lusko Notes.app" Safari.app; do
        mkdir -p "$root/apps/$app/Contents/MacOS"
    done
    local id
    for id in cloud.noet.lusko cloud.noet.lusko.dev cloud.noet.mixer cloud.noet.mixer.dev com.vorssaint.utils com.other.app; do
        mkdir -p "$lib/Application Support/$id" "$lib/Caches/$id" "$lib/HTTPStorages/$id" "$lib/WebKit/$id" \
                 "$lib/Saved Application State/$id.savedState" "$root/tmp/VorssaintShelf/$id"
        : > "$lib/Preferences/$id.plist"
        : > "$lib/Preferences/ByHost/$id.0000-AAAA.plist"
        : > "$lib/HTTPStorages/$id.binarycookies"
    done
    mkdir -p "$lib/Application Support/Lusko/Measure" "$lib/Application Support/Mixer/Measure" \
             "$lib/Application Support/Other" "$lib/Logs/Lusko" "$lib/Logs/Mixer" "$lib/Logs/Other"
    : > "$lib/Logs/LuskoDeveloper-signals.log"
    : > "$lib/Logs/MixerDeveloper-signals.log"
    : > "$root/sudoers/vorssaint-clamshell"
    : > "$lib/Preferences/com.apple.dock.plist"
}

run() {
    : > "$calls"
    HOME="$root/home" TMPDIR="$root/tmp/" PATH="$stubs:$PATH" \
        UNINSTALL_APPLICATIONS_DIR="$root/apps" UNINSTALL_SUDOERS_DIR="$root/sudoers" \
        "$script" "$@" > "$root/out.txt" 2> "$root/err.txt"
    rc=$?
}
snapshot() { (cd "$root" && find home apps sudoers tmp | sort); }

mentions() { grep -q -F -- "$1" "$root/out.txt"; }
expect_listed() { mentions "$1" || fail "$2: expected '$1' in the output"; }
expect_unlisted() { ! mentions "$1" || fail "$2: '$1' must not be in the output"; }
expect_gone() { [[ ! -e "$1" && ! -L "$1" ]] || fail "$2: $1 should be gone"; }
expect_kept() { [[ -e "$1" ]] || fail "$2: $1 should still exist"; }
expect_called() { grep -q -F -- "$1" "$calls" || fail "$2: expected call '$1'"; }
expect_not_called() { ! grep -q -F -- "$1" "$calls" || fail "$2: unexpected call '$1'"; }

lib="$root/home/Library"

# ---- --print lists Lusko only and changes nothing
fixture
before="$(snapshot)"
run --print
[[ $rc == 0 ]] || fail "print exit status $rc"
[[ "$(snapshot)" == "$before" ]] || fail "--print changed the files"
for target in "$root/apps/Lusko.app" "$root/apps/Lusko (Developer).app" \
        "$lib/Application Support/cloud.noet.lusko" "$lib/Application Support/cloud.noet.lusko.dev" \
        "$lib/Caches/cloud.noet.lusko" "$lib/HTTPStorages/cloud.noet.lusko.binarycookies" "$lib/WebKit/cloud.noet.lusko" \
        "$lib/Saved Application State/cloud.noet.lusko.savedState" "$lib/Preferences/cloud.noet.lusko.plist" \
        "$lib/Preferences/ByHost/cloud.noet.lusko.0000-AAAA.plist" \
        "$lib/Application Support/Lusko" "$lib/Logs/Lusko" "$lib/Logs/LuskoDeveloper-signals.log" \
        "$root/tmp/VorssaintShelf/cloud.noet.lusko"; do
    expect_listed "would remove $target" "print"
done
for word in Mixer mixer Vorssaint.app "Vorssaint Utils" com.vorssaint com.other Other.app Safari "Lusko Notes" com.apple.dock; do
    expect_unlisted "$word" "print without flags"
done
# The closed-lid rule stays while Mixer or Vorssaint remains installed.
expect_listed "Keeping the closed-lid sudoers rule" "print with Mixer installed"
# Nothing destructive may run in --print.
for call in "tccutil" "security delete" "defaults delete" "osascript" "pkill"; do
    expect_not_called "$call" "print"
done

# ---- --also-mixer adds Mixer, never Vorssaint
run --print --also-mixer
for target in "$root/apps/Mixer.app" "$root/apps/Mixer (Developer).app" "$lib/Application Support/cloud.noet.mixer" \
        "$lib/Application Support/Mixer" "$lib/Logs/Mixer" "$lib/Logs/MixerDeveloper-signals.log" \
        "$lib/Preferences/cloud.noet.mixer.plist" "$root/apps/Lusko.app"; do
    expect_listed "would remove $target" "--also-mixer"
done
for word in Vorssaint.app com.vorssaint.utils com.other Other.app; do
    expect_unlisted "$word" "--also-mixer"
done

# ---- --also-vorssaint adds Vorssaint, never Mixer
run --print --also-vorssaint
for target in "$root/apps/Vorssaint.app" "$root/apps/Vorssaint Utils.app" "$lib/Application Support/com.vorssaint.utils" \
        "$lib/Caches/com.vorssaint.utils" "$root/apps/Lusko.app"; do
    expect_listed "would remove $target" "--also-vorssaint"
done
for word in Mixer cloud.noet.mixer com.other Other.app; do
    expect_unlisted "$word" "--also-vorssaint"
done

# ---- with no other app installed the closed-lid rule goes, with a password prompt
fixture
rm -rf "$root/apps/Mixer.app" "$root/apps/Mixer (Developer).app" "$root/apps/Vorssaint.app" "$root/apps/Vorssaint Utils.app"
run --print
expect_listed "would remove the closed-lid sudoers rule" "print, nothing else installed"
expect_unlisted "Keeping the closed-lid" "print, nothing else installed"

# ---- unknown options are refused before anything happens
run --everything
[[ $rc == 2 ]] || fail "an unknown option exited $rc, wanted 2"
[[ ! -s "$calls" ]] || fail "an unknown option ran commands"

# ---- the real run, with every system command stubbed
fixture
run
[[ $rc == 0 ]] || fail "real run exit status $rc ($(cat "$root/err.txt"))"
for target in "$root/apps/Lusko.app" "$root/apps/Lusko (Developer).app" "$lib/Application Support/cloud.noet.lusko" \
        "$lib/Application Support/cloud.noet.lusko.dev" "$lib/Application Support/Lusko" "$lib/Logs/Lusko" \
        "$lib/Logs/LuskoDeveloper-signals.log" "$lib/Caches/cloud.noet.lusko" "$lib/WebKit/cloud.noet.lusko" \
        "$lib/HTTPStorages/cloud.noet.lusko" "$lib/HTTPStorages/cloud.noet.lusko.binarycookies" \
        "$lib/Preferences/cloud.noet.lusko.plist" "$lib/Preferences/ByHost/cloud.noet.lusko.0000-AAAA.plist" \
        "$lib/Preferences/ByHost/cloud.noet.lusko.dev.0000-AAAA.plist" \
        "$lib/Saved Application State/cloud.noet.lusko.savedState" "$root/tmp/VorssaintShelf/cloud.noet.lusko"; do
    expect_gone "$target" "real run"
done
for target in "$root/apps/Mixer.app" "$root/apps/Vorssaint.app" "$root/apps/Other.app" "$root/apps/Lusko Notes.app" \
        "$root/apps/Safari.app" "$lib/Application Support/cloud.noet.mixer" "$lib/Application Support/Mixer" \
        "$lib/Logs/Mixer" "$lib/Preferences/cloud.noet.mixer.plist" "$lib/Application Support/com.vorssaint.utils" \
        "$lib/Application Support/com.other.app" "$lib/Application Support/Other" "$lib/Logs/Other" \
        "$lib/Preferences/com.apple.dock.plist" "$root/sudoers/vorssaint-clamshell" \
        "$root/tmp/VorssaintShelf/cloud.noet.mixer" "$root/tmp/VorssaintShelf/com.other.app"; do
    expect_kept "$target" "real run"
done
expect_called "pkill -x Lusko" "real run"
expect_called "pkill -x LuskoDeveloper" "real run"
expect_called "tccutil reset All cloud.noet.lusko" "real run"
expect_called "tccutil reset All cloud.noet.lusko.dev" "real run"
expect_called "defaults delete cloud.noet.lusko" "real run"
for service in cloud.noet.lusko.cloud cloud.noet.lusko.ai cloud.noet.lusko.mega \
        cloud.noet.lusko.dev.cloud cloud.noet.lusko.dev.ai cloud.noet.lusko.dev.mega; do
    expect_called "security delete-generic-password -s $service" "real run"
done
expect_not_called "osascript" "real run with Mixer still installed"
# One-time code keys are 2FA seeds that may exist nowhere else: the default run keeps them.
expect_not_called ".otp" "keeps OTP secrets by default"
expect_listed "Keeping your one-time code keys" "keeps OTP secrets by default (message)"
# Nothing of Mixer, Vorssaint or the system may be named in any command.
for word in mixer Mixer vorssaint Vorssaint com.apple com.other; do
    expect_not_called "$word" "real run command log"
done
grep -E '^(tccutil|security|defaults delete|pkill)' "$calls" | grep -v -E 'lusko|Lusko' \
    && fail "a destructive command named something other than Lusko"

# ---- --include-otp-secrets deletes the OTP service of the selected bundles only
fixture
run --include-otp-secrets
[[ $rc == 0 ]] || fail "include-otp run exit status $rc ($(cat "$root/err.txt"))"
expect_called "security delete-generic-password -s cloud.noet.lusko.otp" "include-otp run"
expect_called "security delete-generic-password -s cloud.noet.lusko.dev.otp" "include-otp run"
expect_not_called "mixer.otp" "include-otp run leaves Mixer alone"
expect_unlisted "Keeping your one-time code keys" "include-otp run"
run --print --include-otp-secrets
expect_not_called "delete-generic-password" "print with include-otp changes nothing"

# ---- the real run with both flags
fixture
run --also-mixer --also-vorssaint
[[ $rc == 0 ]] || fail "all-flags run exit status $rc ($(cat "$root/err.txt"))"
for target in "$root/apps/Lusko.app" "$root/apps/Mixer.app" "$root/apps/Mixer (Developer).app" "$root/apps/Vorssaint.app" \
        "$root/apps/Vorssaint Utils.app" "$lib/Application Support/cloud.noet.mixer" "$lib/Application Support/Mixer" \
        "$lib/Logs/Mixer" "$lib/Application Support/com.vorssaint.utils" "$lib/Preferences/com.vorssaint.utils.plist" \
        "$root/tmp/VorssaintShelf/com.vorssaint.utils"; do
    expect_gone "$target" "all-flags run"
done
for target in "$root/apps/Other.app" "$root/apps/Safari.app" "$root/apps/Lusko Notes.app" \
        "$lib/Application Support/com.other.app" "$lib/Application Support/Other" "$lib/Logs/Other" \
        "$lib/Preferences/com.apple.dock.plist" "$root/tmp/VorssaintShelf/com.other.app"; do
    expect_kept "$target" "all-flags run"
done
expect_called "osascript" "all-flags run removes the sudoers rule"
expect_called "security delete-generic-password -s cloud.noet.mixer.ai" "all-flags run"
expect_called "tccutil reset All com.vorssaint.utils" "all-flags run"

# ---- the target guard
for helper in safe_path; do
    source <(sed -n "/^${helper}() {$/,/^}$/p" Tools/uninstall.sh)
done
HOME="$root/home"
TMPDIR="$root/tmp/"
APPS_DIR="$root/apps"
refuse() { safe_path "$1" && fail "safe_path accepted $1"; }
accept() { safe_path "$1" || fail "safe_path refused $1"; }
refuse "/"
refuse "$HOME"
refuse "$HOME/Library"
refuse "$HOME/Library/Preferences/com.apple.dock.plist"
refuse "$HOME/Library/Caches/com.other.app"
refuse "$HOME/Library/Caches/cloud.noet.lusko/../com.apple.Safari"
refuse "/Applications/Safari.app"
refuse "/etc/sudoers"
accept "$HOME/Library/Caches/cloud.noet.lusko"
accept "$HOME/Library/Application Support/Lusko"
accept "$APPS_DIR/Lusko.app"
accept "$TMPDIR/VorssaintShelf/cloud.noet.lusko"

(( failures == 0 )) || exit 1
print 'UNINSTALL SCRIPT TESTS OK'
