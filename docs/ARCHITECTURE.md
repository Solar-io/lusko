---
title: "Lusko architecture"
tags: [lusko, architecture, update, recovery]
status: active
created: 2026-12-26
---

# Lusko architecture

Only update and recovery are described so far.

## Update and recovery

| Part | File |
|---|---|
| Release feed, verification rules, `--update-from`, the build left behind | `Sources/Vorssaint/Lusko/LuskoUpdateSupport.swift` |
| Network, alerts, Settings rows, the offer at launch | `Sources/Vorssaint/Lusko/Bridge/LuskoUpdater.swift` |
| What is saved; list, prune, clear, rebuild | `Sources/Vorssaint/Lusko/Features/Recovery/LuskoRecoverySupport.swift` |
| The helper process: lock, steps, undo, atomic exchange, result | `Sources/Vorssaint/Lusko/Features/Recovery/LuskoSwapHelper.swift` |
| Entry points | `Sources/Vorssaint/main.swift` |

Flow: the app starts itself as a helper and quits. The helper holds a lock (a Lusko opened meanwhile exits), works,
records the outcome and reopens Lusko. An update only reads the data. Going back builds the old data folder beside
the live one and exchanges data first, app last, so an interruption never leaves the older app with newer data.

Rules for new work:

- A new file or folder that an older build could misread after a format change goes into `LuskoRecovery.stores`.
- Keychain changes, and changes to anything not in that list, must stay readable by the previous release: going
  back does not restore them.
- A new record of a system change still to be undone goes into `LuskoReset.keptKeys` or `keptFiles`, never into
  a saved store.
- The helper's request is untrusted input (any local process can start the binary with the flag).

Backups are in `~/Library/Application Support/Lusko Backups/Before Updates/<bundle id>/`. Design and limits:
[lusko/RECOVERABILITY.md](lusko/RECOVERABILITY.md).
