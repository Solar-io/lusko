#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Solar-io
#
# WP-H H0: builds Lusko's trimmed, pinned rclone helper into Vendor/build-rclone/.
# docs/lusko/WPH-CLOUD-MOUNT.md §4.1.
#
# Adapted from Stash (projects/stash/desktop/app/scripts/build-rclone.sh @ 7cf0fca0), same owner.
#
# Needs only Xcode CLT (curl, tar, shasum) plus Go $GO_VERSION (see Vendor/rclone/PIN). No signing
# identity, no secrets, no network service of ours: the helper is signed later, by build.sh, with
# whatever identity build.sh itself found. Run directly, a missing Go fails loudly. build.sh does
# NOT run this script; it skips an absent helper and builds the app with Cloud Mount unavailable.
#
# Exit codes: 2 toolchain missing/wrong, 3 source checksum mismatch, 4 missing licence or no
# linked modules, 5 built helper differs from PIN, 6 download failed.
#
# Test/override env (all optional): LUSKO_RCLONE_PIN (PIN path; main.go/go.mod/go.sum are read from
# its directory), LUSKO_RCLONE_OUT (output dir), LUSKO_RCLONE_CACHE (source cache root).
set -euo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"
PIN_FILE="${LUSKO_RCLONE_PIN:-$HERE/Vendor/rclone/PIN}"
SRC_DIR="$(cd "$(dirname "$PIN_FILE")" && pwd)"
OUT="${LUSKO_RCLONE_OUT:-$HERE/Vendor/build-rclone}"
# shellcheck disable=SC1090
source "$PIN_FILE"
CACHE="${LUSKO_RCLONE_CACHE:-$HOME/Library/Caches/lusko-rclone}/$LUSKO_VERSION"

mkdir -p "$CACHE"
ARCHIVE="$CACHE/rclone-v$VERSION-source.tgz"
if [ ! -f "$ARCHIVE" ]; then
  if ! curl -fsSL --max-time 300 -o "$ARCHIVE.part" "$SOURCE_URL"; then
    rm -f "$ARCHIVE.part"
    echo "lusko-build-rclone: could not download $SOURCE_URL (offline? set LUSKO_RCLONE_PREBUILT=<dir> to use a prebuilt helper instead)" >&2
    exit 6
  fi
  mv "$ARCHIVE.part" "$ARCHIVE"
fi
GOT="$(shasum -a 256 "$ARCHIVE" | cut -d' ' -f1)"
if [ "$GOT" != "$SOURCE_SHA256" ]; then
  echo "lusko-build-rclone: sha256 MISMATCH (want $SOURCE_SHA256, got $GOT) — refusing" >&2
  rm -f "$ARCHIVE"
  exit 3
fi

if ! command -v go >/dev/null 2>&1; then
  cat >&2 <<EOF
lusko-build-rclone: Go is not installed. Cloud Mount's helper needs Go $GO_VERSION to build.
  Install it (for example: brew install go), then re-run this script, or
  use a prebuilt helper:  LUSKO_RCLONE_PREBUILT=<dir with lusko-rclone and licenses/> ./build.sh
  The rest of Lusko builds without it; Cloud Mount is simply unavailable in that build.
EOF
  exit 2
fi
# Honour a GOTOOLCHAIN the caller set (GOTOOLCHAIN=go$GO_VERSION lets an older Go fetch the pinned one).
export GOTOOLCHAIN="${GOTOOLCHAIN:-local}"
case "$(go version)" in
  "go version go$GO_VERSION "*) ;;
  *) echo "lusko-build-rclone: Go $GO_VERSION is required (PIN); found: $(go version)" >&2
     echo "  Install that version, or run:  GOTOOLCHAIN=go$GO_VERSION $0" >&2
     exit 2 ;;
esac

WORK="$(mktemp -d "${TMPDIR:-/tmp}/lusko-rclone.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/source" "$WORK/build" "$WORK/licenses"
tar -xzf "$ARCHIVE" -C "$WORK/source" --strip-components 1
cp "$SRC_DIR/main.go" "$SRC_DIR/go.mod" "$SRC_DIR/go.sum" "$WORK/build/"
cd "$WORK/build"
# Compile the bytes whose archive hash we checked, not a second download of rclone.
# Only this disposable modfile is changed. The committed dependency graph stays readonly.
export GOWORK=off GOFLAGS= CGO_ENABLED=0 GOOS=darwin
go mod edit "-replace=github.com/rclone/rclone=$WORK/source"

TEMPLATE='{{if and .Module (not .Module.Main)}}{{.Module.Path}}|{{.Module.Version}}|{{if .Module.Replace}}{{.Module.Replace.Dir}}{{else}}{{.Module.Dir}}{{end}}{{end}}'
GOARCH=arm64 go list -mod=readonly -deps -f "$TEMPLATE" . > "$WORK/modules-arm64"
sort -u "$WORK/modules-arm64" | sed '/^$/d' > "$WORK/modules"
[ -s "$WORK/modules" ] || { echo "lusko-build-rclone: no linked modules found" >&2; exit 4; }

"$HERE/Tools/lusko-rclone-helper.sh" collect-licenses "$WORK/modules" "$WORK/licenses"
cp "$PIN_FILE" "$WORK/licenses/PIN"
printf 'rclone %s — MIT (COPYING); linked module licences in module@version directories.\n' "$LUSKO_VERSION" > "$WORK/licenses/README.txt"

GOARCH=arm64 go build -mod=readonly -trimpath \
  -ldflags "-s -X github.com/rclone/rclone/fs.Version=$LUSKO_VERSION" \
  -o "$WORK/lusko-rclone" .
chmod 0755 "$WORK/lusko-rclone"
SIZE="$(wc -c < "$WORK/lusko-rclone" | tr -d ' ')"
if [ "$SIZE" -gt 85000000 ]; then
  echo "lusko-build-rclone: binary $SIZE bytes exceeds 85000000 — refusing" >&2; exit 5
fi
"$WORK/lusko-rclone" version > "$WORK/version"
if [ "$(head -1 "$WORK/version")" != "rclone $LUSKO_VERSION" ]; then
  echo "lusko-build-rclone: version differs from PIN — refusing" >&2; exit 5
fi
# `help backends` rows look like "  name   description" between the header and a blank line.
"$WORK/lusko-rclone" help backends | sed -n 's/^  \([a-z0-9]*\)  .*/\1/p' | sort > "$WORK/backends"
printf '%s\n' $BACKENDS | sort > "$WORK/expected-backends"
if ! diff -u "$WORK/expected-backends" "$WORK/backends"; then
  echo "lusko-build-rclone: backends differ from PIN — refusing" >&2; exit 5
fi
# The NFS server is the whole point of this helper (cmd/serve/nfs), so check it is really linked.
if ! "$WORK/lusko-rclone" serve --help 2>&1 | grep -q '^  nfs '; then
  echo "lusko-build-rclone: 'serve nfs' is not linked — refusing" >&2; exit 5
fi

SHA="$(shasum -a 256 "$WORK/lusko-rclone" | cut -d' ' -f1)"
PINSHA="$(shasum -a 256 "$PIN_FILE" | cut -d' ' -f1)"
# Validate everything before replacing the output. Never leave a half-built directory marked complete.
rm -rf "$OUT"
mkdir -p "$OUT"
mv "$WORK/licenses" "$OUT/licenses"
mv "$WORK/lusko-rclone" "$OUT/lusko-rclone"
cp "$WORK/version" "$OUT/version"
printf 'pin=%s\nbinary=%s\n' "$PINSHA" "$SHA" > "$OUT/.complete"
echo "lusko-build-rclone: $(lipo -archs "$OUT/lusko-rclone") — $(head -1 "$OUT/version") — $SIZE bytes — unsigned (build.sh signs it)"
echo "lusko-build-rclone: $(wc -l < "$OUT/licenses/MODULES.tsv" | tr -d ' ') linked module licences"
echo "lusko-build-rclone: sha256 $SHA"
if [ -n "${PREBUILT_SHA256:-}" ] && [ "$PREBUILT_SHA256" != "$SHA" ]; then
  echo "lusko-build-rclone: note: PIN PREBUILT_SHA256 ($PREBUILT_SHA256) differs from this build; update it if this toolchain is the reference" >&2
fi
