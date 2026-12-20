#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Lusko
#
# WP-I D6. Runs the Chrome extension's node:test suite (no dependencies) and checks the manifest
# and that every file it names exists. Usage: Tests/LuskoChromeExtensionTests.sh
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
ext="$root/Extensions/chrome"
command -v node >/dev/null || { echo "node not found"; exit 2; }

node --test --test-reporter=tap "$ext/test/" 2>&1 | tee /tmp/lusko-chrome-test.$$ | tail -15
grep -q "^# fail 0" /tmp/lusko-chrome-test.$$ || { echo "FAIL: node tests"; rm -f /tmp/lusko-chrome-test.$$; exit 1; }
n=$(sed -n 's/^# pass \([0-9]*\)/\1/p' /tmp/lusko-chrome-test.$$)
rm -f /tmp/lusko-chrome-test.$$
[ "${n:-0}" -ge 7 ] || { echo "FAIL: expected at least 7 passing tests, got ${n:-0}"; exit 1; }

# Manifest: valid JSON, MV3, and every referenced file exists.
node - "$ext" <<'EOF'
const fs = require("fs"), path = require("path");
const dir = process.argv[2];
const m = JSON.parse(fs.readFileSync(path.join(dir, "manifest.json"), "utf8"));
const refs = [m.background.service_worker, m.options_ui.page, ...Object.values(m.icons), ...Object.values(m.action.default_icon)];
let bad = 0;
if (m.manifest_version !== 3) { console.error("manifest_version is not 3"); bad++; }
for (const r of refs) if (!fs.existsSync(path.join(dir, r))) { console.error("missing", r); bad++; }
const perms = [...m.permissions].sort().join(",");
if (perms !== "activeTab,contextMenus,storage") { console.error("unexpected permissions", perms); bad++; }
if (m.host_permissions || m.content_scripts) { console.error("no host access is expected"); bad++; }
if (bad) process.exit(1);
console.log("manifest OK:", refs.length, "referenced files present");
EOF
echo "chrome extension: OK ($n node tests)"
