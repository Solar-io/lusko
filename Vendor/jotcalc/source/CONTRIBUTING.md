# Contributing to JotCalc

JotCalc is open source under the [GNU AGPL v3.0](LICENSE).

## Problems and ideas

Bug reports and ideas go through **Report a problem** in the app (Settings > About, or the
command palette), not the issue tracker. A good bug report has the line you typed, the result
you saw and the result you expected; the report adds the version and platform for you. You
see everything it will send first, and can black out parts of the screenshot. Please do not
include private sheets. A build from source cannot send reports and shows no "Report a problem" entry.

## Pull requests are not accepted

This is a one-maintainer project and outside pull requests are closed without review. If
you want a change, send it as an idea with "Report a problem". You are free to fork the project under the
terms of the AGPL. Because no outside code is merged, there is no CLA or sign-off to
sign.

## Reporting a vulnerability

Do not report it in public. See [SECURITY.md](SECURITY.md).

## Working on a fork or locally

- `npm ci`, then `scripts/check.sh` runs lint, type-check, unit tests, build, e2e, a licence
  check and `npm audit`.
- Conventional commits. A `feat` or `fix` change adds `changes/unreleased/<slug>.json`
  (see [docs/BRANCHING_AND_RELEASE.md](docs/BRANCHING_AND_RELEASE.md)).
