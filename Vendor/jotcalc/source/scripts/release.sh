#!/usr/bin/env bash
# scripts/release.sh — cut a JotCalc release from changes/unreleased/*.json.
#
# Usage:  scripts/release.sh [patch|minor|major]       (default: patch)
#         scripts/release.sh --dry-run [patch|minor|major]
#         DRY_RUN=1 scripts/release.sh ...               (same as --dry-run)
#
# Non-interactive. With entries in changes/unreleased/ it:
#   1. collates them into src/changelog.json, the bundle the app shows in
#      Settings > What's new and in the launch popup, via
#      scripts/changelog-release.py (which validates every entry
#      first and changes nothing if one is malformed);
#   2. bumps the version in package.json and package-lock.json;
#   3. commits those files and the consumed entries as
#      "chore(release): v<version>".
# With no entries it says so and changes nothing. --dry-run prints the plan and
# changes nothing. No tag, no push.
#
# A deploy step may run it before `npm run build`, so the build's
# version (package.json, baked in by vite.config.ts) and the changelog's newest
# release are always the same string.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENTRY_DIR="changes/unreleased"
CHANGELOG="src/changelog.json"
RELEASE_TOOL="${CHANGELOG_RELEASE_TOOL:-$REPO_ROOT/scripts/changelog-release.py}"
# Every path this script writes; the commit holds these and nothing else.
OWNED=(package.json package-lock.json "$CHANGELOG" "$ENTRY_DIR")

BUMP="patch"
DRY_RUN="${DRY_RUN:-0}"
for arg in "$@"; do
  case "$arg" in
    patch|minor|major) BUMP="$arg" ;;
    --dry-run) DRY_RUN=1 ;;
    -h|--help) sed -n '2,22p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "release: unknown argument '$arg' (usage: scripts/release.sh [patch|minor|major] [--dry-run])" >&2; exit 2 ;;
  esac
done
case "$DRY_RUN" in 1|true|yes) DRY_RUN=1 ;; *) DRY_RUN=0 ;; esac

say() { echo "release: $*"; }
die() { echo "release: $*" >&2; exit 1; }
plan() { echo "[DRY_RUN] $*"; }

cd "$REPO_ROOT"
[ -d "$ENTRY_DIR" ] || die "$ENTRY_DIR/ does not exist; this repo has not opted in to the changelog"

CURRENT="$(node -p "require('./package.json').version")"
if [[ ! "$CURRENT" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)$ ]]; then
  die "package.json version '$CURRENT' is not MAJOR.MINOR.PATCH"
fi
MAJOR="${BASH_REMATCH[1]}"; MINOR="${BASH_REMATCH[2]}"; PATCH="${BASH_REMATCH[3]}"

shopt -s nullglob
entries=("$ENTRY_DIR"/*.json)
shopt -u nullglob
if [ "${#entries[@]}" -eq 0 ]; then
  say "no entries in $ENTRY_DIR/; nothing to release (version stays $CURRENT)"
  exit 0
fi

case "$BUMP" in
  major) NEW="$((MAJOR + 1)).0.0" ;;
  minor) NEW="$MAJOR.$((MINOR + 1)).0" ;;
  patch) NEW="$MAJOR.$MINOR.$((PATCH + 1))" ;;
esac

# A file this script commits must not carry someone's unrelated, uncommitted
# edits into the release commit.
dirty="$(git status --porcelain -- package.json package-lock.json "$CHANGELOG")"

if [ "$DRY_RUN" = 1 ]; then
  plan "release: would cut v$NEW ($BUMP, from $CURRENT) from ${#entries[@]} entries: $(printf '%s ' "${entries[@]##*/}")"
  [ -n "$dirty" ] && say "WARNING: uncommitted changes in a release file; a real run would refuse: $(echo "$dirty" | tr '\n' ' ')"
  plan "python3 $RELEASE_TOOL $NEW --repo $REPO_ROOT --changelog $REPO_ROOT/$CHANGELOG"
  plan "npm version $NEW --no-git-tag-version"
  plan "git commit -s -m 'chore(release): v$NEW' -- ${OWNED[*]}"
  exit 0
fi

[ -z "$dirty" ] || die "refusing: uncommitted changes in a file the release commits (commit or discard them first): $(echo "$dirty" | tr '\n' ' ')"
[ -f "$RELEASE_TOOL" ] || die "changelog tool not found: $RELEASE_TOOL"

# Snapshot what the release rewrites, so any failure below puts it all back.
backup="$(mktemp -d)"
cp package.json package-lock.json "$backup/"
[ -f "$CHANGELOG" ] && cp "$CHANGELOG" "$backup/changelog.json"
mkdir -p "$backup/entries" && cp "${entries[@]}" "$backup/entries/"
committed=0
restore() {
  [ "$committed" = 1 ] && return 0
  echo "release: failed; restoring package files, $CHANGELOG and the entries" >&2
  git reset -q -- "${OWNED[@]}" 2>/dev/null || true
  cp "$backup/package.json" "$backup/package-lock.json" .
  if [ -f "$backup/changelog.json" ]; then cp "$backup/changelog.json" "$CHANGELOG"; else rm -f "$CHANGELOG"; fi
  cp "$backup/entries/"*.json "$ENTRY_DIR/"
}
trap 'rc=$?; [ "$rc" -ne 0 ] && restore; rm -rf "$backup"; exit "$rc"' EXIT

python3 "$RELEASE_TOOL" "$NEW" --repo "$REPO_ROOT" --changelog "$REPO_ROOT/$CHANGELOG"
npm version "$NEW" --no-git-tag-version >/dev/null
git add -A -- "${OWNED[@]}"
git commit -q -s -m "chore(release): v$NEW" -- "${OWNED[@]}"
committed=1
say "v$NEW committed ($(git rev-parse --short HEAD)): package.json, package-lock.json, $CHANGELOG, ${#entries[@]} entries consumed"
