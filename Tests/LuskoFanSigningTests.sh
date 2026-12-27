#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Solar-io
#
# Who the root fan helper accepts: builds the requirement the way build.sh does
# and lets codesign judge signed copies of /bin/echo against it. Nothing is
# installed or registered. The accept cases need a Developer ID in the keychain.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'command rm -rf "$work"' EXIT
fail() { echo "✗ LuskoFanSigningTests: $1" >&2; exit 1; }

cat > "$work/main.swift" <<'SWIFT'
print(FanControlIdentifiers.appCodeRequirement ?? "nobody")
SWIFT
# requirement <identity>: the app requirement a build signed by it would enforce.
requirement() {
    ./Tools/lusko-fan-signing.sh "$work/FanControlSigning.swift" cloud.noet.lusko com.vorssaint.utils.fan-control "$1"
    swiftc -o "$work/print" "$work/FanControlSigning.swift" "$work/main.swift" \
        Sources/Vorssaint/Services/FanControl/FanControlXPC.swift \
        Sources/Vorssaint/Services/FanControl/FanControlSupport.swift \
        Sources/Vorssaint/Services/Metrics/TemperatureSensorSelector.swift
    "$work/print"
}

[[ "$(requirement "")" == nobody ]] || fail "a build without a Developer ID must accept nobody"

identities() { security find-identity -v -p codesigning ${${LUSKO_CODESIGN_KC_ARG:-}#--keychain=} 2>/dev/null; }
devid="$(identities | sed -n 's/.*"\(Developer ID Application: .*\)".*/\1/p' | head -1)"
if [[ -z "$devid" ]]; then
    echo "⚠ LuskoFanSigningTests: no Developer ID on this Mac; accept and reject cases skipped"
    exit 0
fi
req="$(requirement "$devid")"
team="${${devid##*\(}%\)}"
[[ "$req" == *"certificate leaf[subject.OU] = \"$team\""* ]] || fail "requirement does not name this team: $req"

# accepts <identity> <identifier>
accepts() {
    cp /bin/echo "$work/probe"
    /usr/bin/codesign ${LUSKO_CODESIGN_KC_ARG:-} --force --timestamp=none --identifier "$2" --sign "$1" "$work/probe" 2>/dev/null \
        || fail "cannot sign with $1"
    /usr/bin/codesign --verify -R="$req" "$work/probe" 2>/dev/null
}
accepts "$devid" cloud.noet.lusko || fail "our signed app is rejected"
! accepts - cloud.noet.lusko || fail "an ad-hoc app is accepted"
! accepts "$devid" cloud.noet.other || fail "another identifier is accepted"
# By hash: two certificates can share one name. One this shell cannot sign with is not a case to judge.
development="$(identities | sed -n 's/^ *[0-9]*) \([0-9A-F]*\) "Apple Development: .*/\1/p' | head -1)"
tried="no development certificate to try"
if [[ -n "$development" ]] && /usr/bin/codesign --force --timestamp=none --sign "$development" "$work/probe" 2>/dev/null; then
    ! accepts "$development" cloud.noet.lusko || fail "a development certificate is accepted"
    tried="development certificate rejected"
fi
! /usr/bin/codesign --verify -R="$req" /bin/ls 2>/dev/null || fail "Apple's own binary is accepted"
echo "✓ LuskoFanSigningTests: team $team accepted; ad-hoc, other identifier and Apple signatures rejected; $tried"
