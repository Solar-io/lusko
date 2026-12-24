# Lusko for Raycast (Float and Capture+)

List, pin and release Lusko Float windows, and drive Lusko's Capture+ screenshots,
from Raycast. One extension holds both command groups (WP-G decision D5; the
directory keeps its Float name so the installer and bundling are unchanged). It talks to Lusko only
through Lusko's AppleScript commands (`Resources/Lusko.sdef` in the app); it opens
no port and makes no network request.

**Status: UNTESTED inside Raycast.** The AppleScript layers in `src/lusko.ts` and
`src/capture.ts` are tested (`npm test`, plus runs against a real Lusko Developer
build). `ray build` and `tsc --noEmit` pass; the command files that use
`@raycast/api` have never been run by the Raycast app itself. It cannot be
published as is (see Licence).

## Commands

| Command | What it does |
|---|---|
| Float Frontmost Window | Pins the window you were just using (no window opens) |
| Float Window | Pick any window; actions float it, or float it for 15, 30 or 60 minutes |
| Manage Floats | Lists floats with time left; show, release, release all |
| Release Float | Releases the frontmost window's float, or the newest |
| Release All Floats | Releases every float |

### Toggles and modules

| Command | What it does |
|---|---|
| Toggle Keep Awake | Turns Keep Awake on or off (`toggle feature`) |
| Toggle Microphone Mute | Mutes or unmutes the microphone (`toggle feature`) |
| Open Lusko Module | Lists every module the app reports and opens the one you pick |

### Capture+ commands

| Command | What it does |
|---|---|
| Capture+ Area | Opens the selection overlay; finishes when you do |
| Capture+ Full Screen | The display under the pointer |
| Capture+ Window | The window you were just using |
| Capture+ Last Area Again | Repeats the last selected area |
| Capture+ Scrolling | Starts a scrolling capture (you scroll, then press Done) |
| Capture+ After Delay | Area, full screen or window after 1 to 300 seconds |
| Capture+ Send Last | Lists your destinations; sends the last capture to the one you pick (a link goes to the clipboard, never into a toast) |
| Capture+ Recent | Lists the latest captures from Lusko's history |
| Open Image in Lusko | Opens a file path, or the clipboard image, in the screenshot editor |

Capture+ commands do what your screenshot default action does with the result.
They need Capture+ **installed**, and **Allow scripts and Raycast** turned on in
Capture+ settings (it ships off). Sending also needs **Allow scripts to send**.
A MEGA destination still asks on screen before its first link. There is no URL
scheme: a web page could use one to capture or send without asking.

### Action commands (root search)

| Command | Arguments | What it does |
|---|---|---|
| Downloader | `url` (required), `format` (optional: Default, MP3, M4A, Opus) | Queues the link in Lusko's Downloader. Default (or empty) uses the Downloader's configured format. `download url "<url>" [format "mp3"]` over AppleScript; the link goes through the Downloader's own validation (http/https only). No URL scheme, so a web page cannot trigger it. A HUD says so when the Downloader is not installed or is off |
| Downloader MP3 | `url` | Same, always MP3, so `downloader mp3` autocompletes |
| Measure | none | Starts Measure's overlay (`start measuring`); a second run does not close it |
| Strike: Fix Text | none | Strike fixes spelling and the sentence ending of the selected text, or the whole field, in the app in front (`writer fix`, the same as Strike's Manual shortcut). It waits for Raycast to close and focus to return first. The HUD says how many things were fixed, or why nothing was written; it never shows your text. Changes text, so it is AppleScript only: no URL scheme |
| Strike: Pause/Resume | none | Pauses Strike for an hour (`writer pause 60`), or resumes it if it is paused (`writer resume`; it asks `writer status` first). Changes state, so AppleScript only |
| Portal | none | Lists the web apps in Lusko's web portal and opens the one you pick |
| Clipboard (Lusko) | none | Opens Lusko's clipboard history (`show clipboard`) |
| Scratchpad | none | Opens the floating Scratchpad window (module command) |

The module panels that these names would collide with are reachable as **Downloader Panel** and **Measure Panel**.

### Module commands (root search)

Each Lusko module has its own no-view command, so typing its name in Raycast's
root search finds it like an app (Raycast shows "Lusko" beside the result). No
`.app` is installed. Each one runs `open module "<address>"`, which only opens;
it never installs or enables anything.

| Type | Opens |
|---|---|
| Scratchpad, Lusko Config, Cloud Mount, Downloader Panel, Filer, Float, Measure Panel, Camera & Mic | the module's panel (`tool/*`) |
| Lusko Config Settings, Cloud Mount Settings, Capture+ Settings, Downloader Settings, Filer Settings, Float Settings, Measure Settings, Strike Settings, Flash Settings, Camera & Mic Settings, Web Portal Settings | its settings page (`settings/*`) |

Web apps you add yourself are not listed; reach them through **Open Lusko
Module**, which lists whatever the app reports.

The list lives in one file, `src/modules.json`. To add a module, add a line and
run `npm run generate`: it rewrites the `module-*` entries in `package.json` and
the thin `src/module-*.ts` files (commit them). `npm test` fails if the app can
produce an address with no command, if a command names no module, or if the
generated files are stale. The app side is read from the Swift sources
(`panelSectionID`, `settingsPageID`, `LuskoWebSeed`), and `./build.sh --test`
runs the same check.

## Requirements

- For the Float commands: Lusko with the Float feature **installed and turned on** (it ships uninstalled).
- Float needs Screen Recording; `Float Window` lists windows through it.
- The first time, macOS asks whether Raycast may control Lusko (Automation). If you
  said no: System Settings > Privacy & Security > Automation.

## Preferences

`Lusko bundle id`: `cloud.noet.lusko` (the default) for Lusko, or
`cloud.noet.lusko.dev` for the Developer build.

## The AppleScript it uses

```applescript
tell application id "cloud.noet.lusko" to list floats          -- JSON text
tell application id "cloud.noet.lusko" to list windows         -- JSON text
tell application id "cloud.noet.lusko" to pin window           -- frontmost window
tell application id "cloud.noet.lusko" to pin window window id 4123 unpin after 30
tell application id "cloud.noet.lusko" to pin window app "Safari" title "Apple"
tell application id "cloud.noet.lusko" to show float "f1"
tell application id "cloud.noet.lusko" to release float "f1"   -- no id: frontmost's, else newest
tell application id "cloud.noet.lusko" to release all floats
```

```applescript
tell application id "cloud.noet.lusko" to capture area then {"copy", "save"}   -- JSON text
tell application id "cloud.noet.lusko" to capture full screen delay 7 then {"send"} destination "local-1"
tell application id "cloud.noet.lusko" to capture window app "Safari" title "Apple"
tell application id "cloud.noet.lusko" to capture last area
tell application id "cloud.noet.lusko" to send last capture destination "local-1"   -- link or path
tell application id "cloud.noet.lusko" to open image "/path/to/shot.png" inspector true
tell application id "cloud.noet.lusko" to list destinations     -- JSON text
tell application id "cloud.noet.lusko" to list captures limit 5 -- JSON text
```

Failures come back as AppleScript error 1 with a plain sentence, which the
extension shows as a toast or HUD.

## Develop

```sh
npm ci --ignore-scripts
npm test        # node's built-in runner, no Raycast needed
npm run dev     # ray develop (needs Raycast)
npm run lint    # ray lint
```

## Licence

The code here is GPL-3.0-or-later like the rest of this repository.
`package.json` says `"license": "MIT"` only because Raycast's manifest schema
accepts nothing else; that field is wrong for this code, and a Raycast Store
submission would need the licence question settled first.
