# Branching and Releases

## Branching

* `main` is always releasable.
* Work on short-lived branches (1 to 3 days of scope) and keep changes small.
* Conventional commits: `feat|fix|docs|chore|refactor|test(scope): summary`.
* Outside pull requests are not accepted. Problems and ideas go through "Report a problem" in the app (see `CONTRIBUTING.md`).

## Changelog (What's new)

* The app shows its own release notes: Settings > About > What's new lists every release, and the first launch of a new build pops up what changed since the version that browser last opened. The notes live in `src/changelog.json`; there is no `CHANGELOG.md`.
* Every `feat` or `fix` commit adds one entry file, `changes/unreleased/<short-slug>.json`, with `{"type": "feature" | "fix", "text": "..."}`. Write the text for the person using the app: what they can now do, or what no longer goes wrong. An internal-only `feat`/`fix` carries a `Changelog: none` line in its commit message instead. `scripts/check.sh` fails a `feat`/`fix` commit with neither.

## Releases

* Versioning is semver (`x.y.z`). `package.json` `version` is the build's version; Vite bakes it into the bundle.
* `scripts/release.sh [patch|minor|major]` cuts a release: it collates `changes/unreleased/*.json` into `src/changelog.json` (features and fixes apart) with `scripts/changelog-release.py`, bumps `package.json` and `package-lock.json`, and commits them as `chore(release): vX.Y.Z`. No entries means no release and nothing changes. `DRY_RUN=1` or `--dry-run` prints the plan only. Python 3 is required for this step.
* Checklist: `scripts/check.sh` passes, known issues are documented, then tag with `git tag -a vX.Y.Z -m "vX.Y.Z"`.

## Publishing an export

The working repo is the source of truth. A public repo, when there is one, receives an export: one squashed commit built from a single commit of `main`, never the working history.

* `npm run release:export -- <commit> <out dir>` (`scripts/release/export`) takes the tracked tree of that commit, leaves out the paths in `scripts/release/private-paths.txt` (notes, logs, test output, local env files, the marker list, any stray or unclear-provenance asset), runs `scripts/release/preflight` on the copy, and only if every gate passes commits it as `Release vX.Y.Z` in `<out dir>` (a new repo, or the previous export, which gets one more commit). It then secret-scans the history it is about to publish and rolls the commit back if that fails. It never adds a remote and never pushes. `<out dir>` must be outside the repo. Push the result yourself.
* `npm run release:preflight -- <dir>` runs the gates alone over any tree. Exit 0 all clear, 1 a finding, 2 a check could not run (never a pass):
  * `tree`: no private path (at any depth), nested `.git`, escaping symlink or file over 5 MB;
  * `private`: no home paths, service labels, assistant-config directories, attribution lines, or private identifiers (host, tool and domain names, secret-store ids, a personal email). The identifiers are matched by SHA-256 digest in `scripts/release/private-markers.json`, which never leaves the working repo: it is on the private-paths list. Add a term by hashing the lowercased value;
  * `secrets`: betterleaks with `scripts/release/betterleaks.toml` (default rules, nothing path-skipped, inline allow comments and ignore files in the tree refused), over the tree and, when `<dir>` is a git repo, over its history. Needs `betterleaks` on `PATH` (or set `BETTERLEAKS`); without it the gate errors;
  * `licences`: LICENSE and NOTICE present, every `package.json` declares a licence, and every shipped package in `package-lock.json` is on `scripts/release/licence-allowlist.json` (the same list `scripts/check-licenses.mjs` uses);
  * `provenance`: every binary asset (known extension, or any file with a NUL byte) has an entry in `scripts/release/provenance.json` with a source and licence. The manifest is read from the gate's own directory, never from the tree being checked.
* Single gates: `scripts/release/check-tree|check-private|check-secrets|check-licences|check-provenance <dir>`, and `check-secrets --history <repo>`.
* The gates have tests: `node --test scripts/release/test/gates.check.mjs` plants a secret, a marker, a suppression file and so on in scratch trees and expects each gate to fail.
* Before publishing: `scripts/check.sh` passes, the export's preflight passes, and `README`, `LICENSE` and the disclaimer are in the export. The gates run from the working repo, so the export itself needs no marker list.

## Hotfix

* Branch from the tag `vX.Y.Z`, fix, tag `vX.Y.(Z+1)`.
