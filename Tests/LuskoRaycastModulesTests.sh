#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Lusko
#
# Drift check for the Raycast extension's per-module root-search commands: every module address
# the app can produce has a command and every command points at a module
# (integrations/raycast-lusko-float/src/modules.test.ts). Needs node only, not Raycast or npm ci.
# Counts the tests it ran, so a runner that silently ran nothing fails.
set -uo pipefail
cd "$(dirname "$0")/../integrations/raycast-lusko-float" || exit 1
if ! command -v node >/dev/null 2>&1; then
  echo "  SKIP: node not installed; Raycast module drift check not run"
  exit 0
fi
out="$(node --test src/modules.test.ts 2>&1)"; rc=$?
passed="$(printf '%s\n' "$out" | sed -n 's/^ℹ pass \([0-9]*\)$/\1/p')"
if [ "$rc" -ne 0 ] || [ "${passed:-0}" -lt 7 ]; then
  printf '%s\n' "$out" >&2
  echo "  FAIL: Raycast module drift check (rc=$rc, passed=${passed:-0})" >&2
  exit 1
fi
echo "Raycast module drift check: ${passed} tests passed"
