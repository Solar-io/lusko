# JotCalc

A natural-language calculator notepad. Type lines like `rent = $1,250`, `today + 200d` or
`5 km + 300 m to ft`, and each line shows its result beside it, recalculating as you edit.
It is a local-first PWA: your sheets live in your browser (IndexedDB), the app works
offline, and there is no account.

Licensed under the [GNU AGPL v3.0](LICENSE) (open source). If you host a modified version
for other people to use over a network, the AGPL requires you to offer them its source.

## Features

- Reactive two-pane editor: sheet list and a ruled ledger with a result column per line
- Variables, `lineN` references, section subtotals, labels and comments
- Units and conversions, dates and durations, money and offline-cached currency and crypto rates
- Light, dark and auto themes; phone layout with a calculator keypad
- Sheets save as you type; export and import; installable as a PWA

## Run it

```sh
npm ci
npm run dev        # http://localhost:5173 (set JOTCALC_PORT to change it)
npm run build      # type-check and build into dist/ (no usage beacon)
npx vitest run     # unit tests
scripts/check.sh   # lint, types, unit tests, build, e2e, licences, audit
```

Node 22 or newer. The build is static: serve `dist/` with any static file server
(use SPA fallback to `index.html`). Python 3 is needed only for `scripts/release.sh`.

## Network requests and privacy

JotCalc has no account and no tracking cookies. Your sheets never leave your browser.
The app makes these requests:

- `api.frankfurter.dev`: fiat exchange rates. Source: European Central Bank (via Frankfurter), no key
- `api.coingecko.com`: crypto prices, one request for all coins. Powered by CoinGecko (public keyless API, their terms apply)
- the jotcalc.io usage endpoint: anonymous usage counts, described below
- the problem-report server, only when you choose to send a report, and only in a build that was given its settings (see below)

Both rate sources are credited in the app, in the status bar next to the rates age and in Settings.

The jotcalc.io build counts a few anonymous actions (the app opening, a sheet showing a
calculated value) so we know what gets used. No cookies, and nothing you type is ever sent.
Turn on Do Not Track in your browser to opt out. The beacon is built in only when
`JOTCALC_BEACON_URL` is set at build time; a plain `npm run build` has no usage counts at all.

Build-time settings, all optional. A plain `npm run build` sets none of them and sends nothing:

| Variable | What it sets |
| --- | --- |
| `JOTCALC_BEACON_URL` | the usage counts endpoint; unset, empty or `off` builds without it |
| `JOTCALC_REPORT_ENDPOINT` | upload URL of the problem-report server |
| `JOTCALC_REPORT_PUBKEY` | the app's public key for sealing reports (base64) |
| `JOTCALC_REPORT_KEY_ID` | that key's ID, 1 to 255 |
| `JOTCALC_REPORT_HMAC` | the request signing key, 64 hex characters (a build secret: it ends up in the built files, never commit it) |

All four `JOTCALC_REPORT_*` settings are needed; with any missing or malformed the build has no
way to send a report, makes no request, and shows no "Report a problem" entry.

Fonts (IBM Plex) are bundled with the app, so nothing loads from a third-party font host.
Rates are cached locally so conversions keep working offline.

## Reporting a problem

Use **Report a problem** in the app (Settings > About, or the command palette). It shows you the
screenshot and everything that will be sent (app version, platform, recent errors, your notes) and
lets you black out parts of the screenshot first, and you can add an email address if you want a
reply (optional). Please do not include private sheets. Sending needs a build with the report
settings above; a build from source shows no "Report a problem" entry. The code behind the dialog is vendored in [vendor/reporter](vendor/reporter/VENDORED.md).

## About using JotCalc

JotCalc is provided as is, with no warranty and no support promised, and you are responsible for
backing up your own sheets. The full notice, which the app also shows on first run, is in
[DISCLAIMER.md](DISCLAIMER.md).

## Project layout

- `src/modules/engine`: calculation engine (worker, date pre-pass, units)
- `src/components`, `src/state`, `src/services`, `src/lib`: UI, stores, database, helpers
- `tests/unit`, `tests/e2e`: Vitest and Playwright suites
- `docs/`: [architecture](docs/ARCHITECTURE.md), [requirements](docs/REQUIREMENTS.md), [branching and releases](docs/BRANCHING_AND_RELEASE.md)

## Contributing and security

Problems and ideas go through "Report a problem" in the app; pull requests from outside are not
accepted. See [CONTRIBUTING.md](CONTRIBUTING.md). Report vulnerabilities privately, as described in
[SECURITY.md](SECURITY.md). Third-party licences: [NOTICE](NOTICE).
Fonts (IBM Plex) are bundled with the app, so nothing loads from a third-party font host.
Rates are cached locally so conversions keep working offline.

## Project layout

- `src/modules/engine`: calculation engine (worker, date pre-pass, units)
- `src/components`, `src/state`, `src/services`, `src/lib`: UI, stores, database, helpers
- `tests/unit`, `tests/e2e`: Vitest and Playwright suites
- `docs/`: [architecture](docs/ARCHITECTURE.md), [requirements](docs/REQUIREMENTS.md), [branching and releases](docs/BRANCHING_AND_RELEASE.md)

## Contributing and security

Issues are welcome; pull requests from outside are not accepted. See
[CONTRIBUTING.md](CONTRIBUTING.md). Report vulnerabilities privately, as described in
[SECURITY.md](SECURITY.md). Third-party licences: [NOTICE](NOTICE).
