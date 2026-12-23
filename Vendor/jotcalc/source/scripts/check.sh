#!/usr/bin/env bash
# scripts/check.sh: the checks a change must pass. Run it locally before proposing anything.
#
#   scripts/check.sh            everything
#   SKIP_E2E=1 scripts/check.sh skip the Playwright suite (needs: npx playwright install chromium)
#   BASE=origin/main scripts/check.sh   commit range for the changelog-entry check
#
# Steps: lint, type-check + build, unit tests (fails if none ran), e2e, runtime licence
# allow-list, npm audit (high and above, runtime only), and the changelog-entry rule
# (every feat/fix commit adds changes/unreleased/*.json or says "Changelog: none").
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

step() { printf '\n== %s\n' "$*"; }
fail() { echo "check: FAILED: $*" >&2; exit 1; }

step "lint"
npm run lint

step "type-check and build"
npm run build

step "unit tests"
out="$(mktemp)"
NO_COLOR=1 FORCE_COLOR=0 npx vitest run --no-color 2>&1 | tee "$out"
count="$(grep -E '^ +Tests +' "$out" | grep -oE '[0-9]+ passed' | grep -oE '[0-9]+' | head -1 || true)"
rm -f "$out"
[ -n "${count:-}" ] && [ "$count" -gt 0 ] || fail "no unit tests ran"
echo "unit tests: $count passed"

if [ "${SKIP_E2E:-0}" = 1 ]; then
  step "e2e (skipped: SKIP_E2E=1)"
else
  step "e2e"
  npm run test:e2e
fi

step "runtime licences"
node scripts/check-licenses.mjs

step "npm audit (runtime, high and above)"
npm audit --omit=dev --audit-level=high

step "changelog entries on feat/fix commits"
base="${BASE:-origin/main}"
if git rev-parse --verify -q "$base" >/dev/null; then
  missing=""
  while read -r sha; do
    [ -z "$sha" ] && continue
    subject="$(git log -1 --format=%s "$sha")"
    case "$subject" in
      feat:*|feat\(*|feat!*|fix:*|fix\(*|fix!*)
        if git log -1 --format=%B "$sha" | grep -qiE '^Changelog: none'; then continue; fi
        if git show --name-only --format= "$sha" | grep -q '^changes/unreleased/.*\.json$'; then continue; fi
        missing="$missing\n  $sha $subject" ;;
    esac
  done < <(git rev-list --no-merges "$base..HEAD")
  [ -z "$missing" ] || fail "feat/fix commits without a changes/unreleased entry or 'Changelog: none':$(printf '%b' "$missing")"
  echo "ok"
else
  echo "skipped: no $base to compare against"
fi

printf '\ncheck: all steps passed\n'
