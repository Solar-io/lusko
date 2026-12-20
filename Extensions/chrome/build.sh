#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Lusko
#
# Zips the extension into Extensions/chrome/dist/lusko-chrome-<version>.zip (for sharing or the
# Chrome Web Store). For your own browser you do not need this: load the folder unpacked.
set -euo pipefail
cd "$(dirname "$0")"
version=$(node -e 'console.log(JSON.parse(require("fs").readFileSync("manifest.json","utf8")).version)')
[ -f icons/icon-128.png ] || node make-icons.mjs
mkdir -p dist
out="dist/lusko-chrome-$version.zip"
rm -f "$out"
zip -qr "$out" manifest.json background.js options.html options.js lib icons
echo "$out"
unzip -Z1 "$out"
