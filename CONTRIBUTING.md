# Contributing to Lusko

Lusko aims to stay small, native and readable. Contributions are accepted
under GPL-3.0-or-later unless stated otherwise.

## Getting started

You need macOS 14 or newer, Apple Silicon and the Xcode Command Line Tools.
The project builds with `build.sh`, without an Xcode project or external package
dependencies. `Package.swift` supports editor indexing; it does not assemble or
sign the app bundle.

```sh
git clone https://github.com/Solar-io/lusko.git
cd "$(basename Solar-io/lusko)"
./build.sh --dev
./build/LuskoDeveloper --selftest
./build.sh --test
```

To install and launch the separate Developer app, use `./build.sh --dev --install`.
It has its own preferences and permissions and does not replace the official app.
A plain `./build.sh` builds the optimized variant used by CI; its health check is
`./build/Lusko --selftest`.

### Stable signing

Developer and install builds automatically try to create a stable local signing
identity when none is available. You can also run `./Tools/setup-signing.sh`.
Keep that identity across rebuilds: ad-hoc signatures change with the binary and
can invalidate macOS permission grants. Check the build output for signing
failures. For stale grants, see [troubleshooting](docs/TROUBLESHOOTING.md#resetting-permissions).

Official releases use Developer ID signing and notarization, done by the maintainer outside
this repository. Local signing does not produce an official release.

### Forks: update source

Release builds read the GitHub Releases of `Solar-io/lusko`, trust only
`github.com` release downloads from that repo (redirects only to GitHub's own
hosts) and Team ID `ZRXRQEURGW`. A fork should point at its own repository
by adding these keys to its `Info.plist`; invalid values fall back to the defaults.

| Key | Meaning |
|---|---|
| `LuskoUpdateRepo` | `owner/name` of the GitHub repo whose releases are read and trusted (default `Solar-io/lusko`). |
| `LuskoUpdateTeamID` | 10-character Team ID the downloaded app must be signed by. |

## Scope and implementation

Before a substantial feature, send the idea through the in-app reporter or
open a draft PR to discuss the direction. Explain the user need, required permissions, dependencies
and ongoing maintenance. Prefer existing macOS capabilities and repository code
over a new subsystem. Keep each PR focused on one independently useful change.

- Source paths keep upstream's `Vorssaint` name; Lusko's own modules are in
  `Sources/Vorssaint/Lusko`. App lifecycle lives in `Sources/Vorssaint/App`, shared catalogs and preferences
  in `Core`, behavior in `Services`, views in `UI`, and diagnostics in `Support`.
  Keep reusable decisions outside views where they can be tested.
- Check other callers and the upgrade path when fixing shared behavior.
- New features belong in the feature catalog, with availability and permission
  checks on every entry point. Optional background work should stop when disabled.
- User preferences must participate in settings backup. Machine-specific state
  and private content need an explicit exclusion.
- Update every locale in `AppLanguage.allCases`, including feature-specific
  string catalogs. A new language also needs its locale registration, localized
  permission prompts where applicable, and coverage tests.
- New source files retain the project's SPDX license and copyright headers.

Sensor changes should include a dump from `./build/Lusko --sensors` and the
Mac model. Selection logic lives in `TemperatureSensorSelector` and `SystemMonitor`.

## Validation

Documentation-only changes need a diff and link check. For code changes, run the
relevant tests; `./build.sh --list-tests` lists suites and
`./build.sh --test-suite=NAME` selects one. Behavior tests should fail without the
fix and preserve legitimate use, rather than pinning private implementation text.

The test executable compiles a selected set of sources, so passing tests does not
prove the app builds. Build the app and run its selftest for runtime, UI or bundled
resource changes. CI also checks the optimized build, selftest, tests and packaging.
Builds should finish without warnings.

For behavior involving windows, permissions or hardware, describe what you actually
verified and on which Mac and macOS version. Include display, Spaces or language
details when relevant, and state what remains untested. Compilation and static
inspection alone do not demonstrate an interaction on a real Mac.

## Pull requests

Explain the behavior before and after, the scope and validation. Use
`type(scope): lowercase imperative phrase` for the title and reuse an existing
scope where possible. Open unfinished work as a draft and name what is missing.
The [template](.github/PULL_REQUEST_TEMPLATE.md) is a prompt, not a form.

Leave version bumps and `CHANGELOG.md` to the maintainer. Describe the user-visible
effect in the PR so it can become a release note with your credit.

Public GitHub issues are off. Problems are reported from inside the app, so a PR
needs no issue reference: say what it fixes and how you checked it.

For agent-assisted work, see [contributing with an agent](docs/AI-CONTRIBUTIONS.md).
Bug reports and feature requests go through the in-app reporter (**Report a Problem or Idea…**), not GitHub issues; see [support](SUPPORT.md).
Report vulnerabilities through [private security reporting](SECURITY.md).

## Releases

Official builds are signed with a Developer ID and notarized by the maintainer, outside this repository. A local
build is not an official release.
