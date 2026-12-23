# Vendored: the shared report package

`src/` is a copy of the shared in-app report package (GPL-3.0-or-later, same author), the code
behind the "Report a problem" dialog: it captures a screenshot and context, seals the report to
the app's public key and uploads it to a drop box, or queues it in this browser until the box
answers. It is vendored so a plain clone of this repo builds on its own. `UPSTREAM` records the
upstream commit the copy was taken from.

- The package is GPL-3.0-or-later; JotCalc is AGPL-3.0. GPLv3 section 13 lets the two be combined,
  and the combined work is distributed under the AGPL. The one runtime dependency is
  `libsodium-wrappers` (ISC), listed in the root `package.json`.
- Local changes against the upstream copy, kept small so a re-sync is a diff review:
  - the example URL in `types.ts` is a placeholder, and comments that pointed at private docs are
    reworded;
  - the browser outbox database is named `report-outbox-<app>` (upstream's name carries the service's name);
  - `outbox.ts` declares its fields instead of using constructor parameter properties (this project's
    TypeScript settings forbid them.
- Not copied: the package's own tests.
- How JotCalc uses it: `src/report/`; build settings are described in the README.
