<h1 align="center">Lusko</h1>

<p align="center">
  One menu bar icon doing the job of a dozen paid Mac apps.<br>
  Install only what you use.
</p>

<p align="center">
  <a href="#install">Install</a> ·
  <a href="#screenshots">Screenshots</a> ·
  <a href="#what-lusko-adds">What Lusko adds</a> ·
  <a href="#everything-it-does">Features</a> ·
  <a href="#private-by-default">Privacy</a> ·
  <a href="CHANGELOG.md">Changelog</a> ·
  <a href="docs/DISCLAIMER.md">Disclaimer</a> ·
  <a href="SUPPORT.md">Support</a>
</p>

<p align="center">
  <a href="#what-you-need"><img src="https://img.shields.io/badge/macOS-14%2B%20Apple%20Silicon-black" alt="macOS 14 and newer, Apple Silicon"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0--or--later-blue" alt="License GPL 3.0 or later"></a>
</p>

Lusko is a menu bar app for macOS that puts the utilities Mac users usually buy one by one behind a single icon: per app volume, a system monitor, a better window switcher, window snapping, Dock previews, clipboard history, text snippets, a file shelf, an uninstaller and much more. There is no account, no analytics and no subscription.

## Screenshots

<table>
  <tr>
    <td width="50%"><img src="docs/assets/screenshots/command-bar.jpg" alt="Command Bar searching for disk, with apps, Lusko tools and System Settings panes in one list"><br><b>Command Bar.</b> One shortcut for apps, Lusko tools, settings, snippets, files and quick maths.</td>
    <td width="50%"><img src="docs/assets/screenshots/processes.jpg" alt="Processes view grouping helper processes under each app, with memory, CPU and GPU columns"><br><b>Processes.</b> Real memory per app with its helpers added together, plus CPU, GPU and where each one starts from.</td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/assets/screenshots/network-connections.jpg" alt="Network Connections view with a world map of remote hosts, the country of each connection and top talkers"><br><b>Network connections.</b> Which process talks to which host and country, on a map.</td>
    <td width="50%"><img src="docs/assets/screenshots/disk-usage.jpg" alt="Disk Usage ring chart of Macintosh HD with a sortable folder list"><br><b>Disk Usage.</b> A ring, treemap or column view of what fills your disk, drawn while the scan runs.</td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/assets/screenshots/dictation.jpg" alt="Dictation settings with the recording pill and its waveform at the bottom of the screen"><br><b>Dictation.</b> Hold a shortcut, speak, let go. Speech is recognised on this Mac.</td>
    <td width="50%"></td>
  </tr>
</table>

## Install only what you use

Choose individual features or start with a preset. Uninstalled features stop loading and disappear from the interface; reinstalling restores their settings. Setup asks only for the permissions your choices need.

Reorder or hide panel sections, choose a compact layout, and export settings to another Mac. The app supports more than a dozen languages.

## What Lusko adds

Most of these do a job people otherwise buy a separate app for. They are specific to Lusko. Several start uninstalled; add them from Additional applications, at the foot of the sidebar.

### Writing and speaking

- **Strike.** Fixes the end of your sentences and obvious spelling mistakes as you type, in any app. The language model runs on this Mac by default; nothing goes over the network except a model download you start, or a server you choose and agree to in Lusko settings › AI Models. Modes are set per app: Automatic, Sentence-end or Manual with a shortcut.
- **Dictation.** Hold a shortcut, speak, let go: what you said is typed into the app you are in, copied, or both. Speech is recognised on this Mac.
- **Ask AI** (pre-release builds). Select text in any app, then translate, shorten or explain it with the AI model you chose. Nothing is replaced until you press Replace. The selected text goes to that model, so it leaves this Mac if you chose an online one.

### Files and clipboard

- **Filer.** Tidies folders automatically: when a file in a watched folder matches a rule, Filer moves, renames, tags or archives it. New rules only preview what they would do, every run can be undone, and nothing is ever deleted (the Trash is as far as it goes). It includes Organizer, which renames and sorts files from what is inside them; its AI part stays off until you turn it on and choose a provider.
- **Clipboard Organizer.** Keeps far more clipboard history than the built-in list, sorts it into columns by type, and keeps favorites in permanent collections. Everything stays on this Mac.
- **Cloud Mount.** Connects cloud accounts and mounts them as folders in Finder, including MEGA. Mounted accounts are reached over the network, and other apps on this Mac can reach them too.
- **Downloader.** Downloads videos and audio from web pages into a folder you choose, using yt-dlp and ffmpeg, which run only while a download is active. A Chrome extension in [Extensions/chrome](Extensions/chrome) sends the current page to it through a `lusko://` link.
- **Renamer.** Renames many files and folders at once: find and replace, added text, numbering, case and dates, with a preview before anything changes and an undo for the last batch.
- **Disk Usage.** Scans a folder or disk and shows what fills it as a ring chart, a treemap or columns. Reveal items in Finder or move them to the Trash.
- **Flash.** Writes a disk image to a USB stick or SD card. It asks for your administrator password each time and nothing stays running afterwards.

### Screen and windows

- **Web Portal.** Pins web apps in their own windows, each environment with its own separate login. Adding one is an edit to Lusko's config file.
- **Measure.** Press a shortcut and measure anything on screen: hover for the size of the space under the pointer, or drag a box that snaps to the object inside it.
- **Float.** Pins any window as a small always-on-top view that keeps updating while you work in something else. Needs Screen Recording; protected streaming video appears black. A Raycast extension for it lives in [integrations/raycast-lusko-float](integrations/raycast-lusko-float).
- **Edit File.** Drop a picture to crop, straighten, rotate or resize it, adjust its light and color, add a filter, paint over something to erase it, fix red eyes, draw and write on it, lay another picture or your signature on top, or remove, blur or replace its background, all on your Mac. Camera RAW files open too. Print or share the result, save it as JPEG, PNG, HEIC, PDF, TIFF, GIF or AVIF (where your macOS can write it), and have a copy made to fit a size such as under 2 MB. Give other pictures the same turns, size, light and filter in one go, or put several pictures into one, side by side, stacked or in a grid. Drop a video to trim, crop, turn or flip it, cut out a part, add text, or join another clip. It always saves a copy and never changes the original file.
- **Converter.** Drop pictures, videos, sound files or a mix of them and pick what each kind becomes: JPEG, PNG, HEIC, WebP, AVIF, TIFF, GIF or PDF; MP4, WebM or GIF; M4A, MP3, WAV, FLAC, AIFF or Opus, including the sound out of a video. Have each new file fit under a size in MB, put several pictures into one PDF, and save next to the original or in one folder. All on your Mac; your files are never changed.
- **JotCalc.** A calculator notepad: write sums in plain lines, with units and currencies, and keep your sheets. Works offline; live exchange rates can be switched off. It is [JotCalc](Vendor/jotcalc), bundled under the AGPL-3.0.
- **Capture+.** Extends screenshots with annotation tools and sends a capture straight to a folder you choose or to your MEGA account. Nothing is sent anywhere until you pick a destination.
- **Desk setups** (pre-release builds). Saves which windows go where across your monitors and brings it all back with one shortcut.

### Everyday

- **One-time codes.** Keeps the two-factor codes for your websites in the menu bar: click a code to copy it, and the clipboard clears itself 30 seconds later. Add accounts by scanning a setup QR code on screen, pasting a setup link or typing the key, including a Google Authenticator export. The keys stay in your login Keychain, and by default the codes appear only after Touch ID or your password.
- **Time Zones** (pre-release builds). Shows the time in the cities you work with, in the menu bar and in a panel where one slider moves them all together. Type "3pm Berlin" to read it in your own time, or let it find a time when everyone is at work and copy the times to send. City data comes with macOS, so it works offline and never asks for your location.
- **Lusko noticed** (pre-release builds). Spots a line you type or copy again and again and offers to make it a text snippet, and files you keep moving the same way, for which it offers a move rule. Off until you turn it on. Everything stays on your Mac, and what is still being counted is not saved in readable form.
- **Camera & Mic.** Keeps your webcam's settings after a replug or a wake, pins the microphone your calls use, and checks whether it is ready for a call.
- **Processes.** Shows how much memory each app really uses, with all of its helper processes added together, and where each process starts from.
- **Player.** Plays the audio of a YouTube video, playlist or live stream from the menu bar. Audio only.
- **Now Playing.** Shows and controls what is playing in Apple Music and Spotify: as a card, a line of text, the album cover or buttons in the menu bar, and in a small floating player.
- **Jiggler.** Keeps your Mac and your chat status awake by nudging the pointer or tapping a harmless key now and then, each with its own switch and interval.
- **Menu bar apps and Lusko Config.** Place Lusko tools, or other apps, as their own menu bar icons. Lusko Config is the settings page for Lusko's config file.
- **Feedback reports.** Send a redacted problem report from inside the app. Nothing is sent unless you choose to.

## Everything it does

### Sound

- **Volume mixer.** Set volume per app, boost quiet audio past 100%, and pin or reorder favorites. No audio driver required.
- **Per app output.** Play music through speakers while a call uses your headset.
- **Output switcher.** Switch audio outputs with a shortcut and lower the volume when headphones disconnect.
- **Microphone tools.** Choose a preferred input, adjust its level on supported devices, and mute all microphones with one shortcut.
- **Music app blocker.** Prevent unwanted Music launches after detected playback-button presses. Requires Accessibility.

### Know what your Mac is doing

- **System monitor.** CPU, GPU, memory, temperatures, battery health and power use, with history graphs and a view of energy-hungry apps.
- **Fan Control (beta).** Set manual fan speeds or temperature curves and monitor live RPM. Setting speeds needs a build signed with a Developer ID, such as the official download.
- **Menu bar readouts.** Put your chosen readings, usage bars, battery time or fan speed directly in the menu bar.
- **Network.** See live traffic, session totals and your local IP address, or run a speed test.
- **Alerts.** Get notified about sustained CPU load, high temperatures, memory pressure, low disk space or low battery.

### Windows and the Dock

- **App switcher.** Switch between apps and windows with live previews, search and display filters. A simpler mode works without screen capture.
- **Window layout.** Snap windows into layouts, move them between displays and restore earlier positions using shortcuts, screen edges or modifier-drag gestures.
- **Dock Preview.** Hover over Dock icons to preview windows across desktops. Switch, close or move them from the preview.
- **Dock clicks.** Click an active app's Dock icon to minimize, hide or cycle through its windows.
- **Maximize windows.** Use the green button to fill the screen without creating another Space.
- **Fixed Space order.** Keep Spaces in the order you set instead of rearranging them by recent use.
- **Quit on close.** Quit selected apps when their last window closes.
- **Quit and close protection.** Prevent accidental ⌘Q or ⌘W with a hold, double press or extra modifier, per app.

### Keyboard and mouse

- **Text snippets.** Expand short triggers into text with clipboard, date and time variables, or insert snippets from a searchable menu.
- **Smooth scrolling.** Give your mouse wheel a fluid glide with adjustable speed and response.
- **Pointer acceleration.** Disable mouse acceleration and restore your previous setting when turned off.
- **Linear scrolling.** Make every mouse wheel notch scroll the same number of lines, however fast the wheel spins.
- **Focus follows mouse.** Bring the window under the pointer forward after an adjustable pause.
- **Scroll direction.** Invert vertical and horizontal mouse scrolling independently of the trackpad.
- **Scroll sideways while holding a key.** Turn vertical wheel movement into horizontal scrolling while holding a chosen key.
- **Side buttons.** Use mouse Back and Forward buttons in Finder, browsers and compatible apps.
- **Mouse button shortcuts.** Assign keys to extra buttons and side wheels, or use button-drag gestures for Spaces and Mission Control.
- **Middle click.** Turn a three-finger trackpad press into a middle click.
- **Extra click filter.** Ignore accidental rapid clicks from worn mouse buttons without delaying normal clicks.
- **Key debounce.** Filter repeated letters caused by a worn keyboard.
- **Super key.** Use Caps Lock or a right-side modifier as a shortcut combination, with a separate tap action and app exclusions.
- **Keyboard shortcuts.** Manage feature shortcuts in one place.

### Clipboard, files and links

- **Clipboard history.** Search local text, image and file history, pin favorites, preview entries and paste with shortcuts.
- **Auto clear clipboard.** Clear the system clipboard after a delay, sleep or lock, while keeping saved history.
- **Paste as plain text.** Paste without formatting while preserving the original clipboard content.
- **Shelf.** Park files, text and links near your cursor while dragging, then drop or share them later.
- **Finder shortcuts.** Move files with ⌘X and ⌘V, rename with F2, or paste copied images as PNG files.
- **Clean URL.** Remove tracking parameters from links, manually or automatically.
- **Disk image installer.** Install an app from a mounted disk image and eject it, with optional download cleanup.

### Everyday tools

- **Dynamic Island.** Keep music, notifications, calendars, timers, downloads and everyday controls around the camera cutout, or a simulated one on other Macs, with optional lyrics, a live equalizer and camera preview.
- **AI agents.** Follow Claude, Codex, OpenCode, GitHub Copilot and Cursor in the Dynamic Island: tokens, models, projects and live work, plan limits for Claude and Codex, with a notice when a long task finishes.
- **Command Bar.** Search apps, windows, files, clipboard history, snippets and app menu commands from one field. Calculate, convert units, find emoji or run saved scripts.
- **Quick panel.** Open a floating palette of favorite tools.
- **Quick toggles.** Switch appearance, hide desktop icons, eject disks, empty the Trash, lock the screen and more.
- **Quit apps.** See every open app in one list and quit them one by one, all at once or all but the one in front.
- **Radial menu.** Open a customizable wheel of apps, files, shortcuts and tools around the pointer.
- **Scratchpad.** Keep autosaved notes in tabs, with Markdown preview and export, in a floating window or Dynamic Island.
- **Cleaning Mode.** Lock keyboard input while cleaning, with a black screen or a small visible indicator.
- **Wallpaper.** Pick a still wallpaper without opening System Settings.

### Capture and create

- **Screen capture.** Switch between screenshots, recording, text recognition and color picking in one selector with a pixel magnifier.
- **Screenshot.** Capture an area, window, screen or scrolling page. Annotate, crop, redact, add backgrounds and watermarks, and pin captures.
- **Screen recording.** Record with separate system-audio and microphone tracks. Trim, cut, add automatic zooms, blur private details and export video or GIFs.
- **Camera preview.** Check your camera in a floating mirror or Dynamic Island before a call.
- **Copy text from screen.** Recognize text offline from any screen area, or read a QR code.
- **Color picker.** Copy a screen color as HEX, RGB, HSL or SwiftUI code.
- **Media tools.** Compress and edit videos, batch-convert images, add watermarks, make GIFs and extract text, all locally.

### App management

- **App updates.** Check store apps, package-managed apps and supported developer feeds in one list.
- **Cleaner.** A window of its own, where one scan fills every screen: caches and logs, the Trash, large and old files, duplicates, similar photos, screenshots, iPhone backups, old installers, project folders you can build again, Docker images nothing uses, browser history and tracking cookies, and leftovers of removed apps. You review each job before anything moves, and Undo puts back what went to the Trash. Include and exclude folders and file types with wildcards. The safe part can clean itself on a schedule.
- **Uninstaller.** Remove apps and review their related caches, preferences and helpers before moving them to the Trash. It is a screen of the Cleaner window.
- **Homebrew manager.** Search, install and remove formulae and casks without opening a terminal.
- **Port manager.** Find processes listening on network ports and stop them.

### Energy and display

- **Keep awake.** Keep your Mac working on a timer, with the lid closed, or while selected apps, power or external displays are present.
- **Displays.** Control individual displays and brightness, with hardware control where supported and software dimming as a fallback.
- **Extra brightness.** Use a MacBook Pro XDR display's HDR headroom to go beyond its normal maximum brightness.
- **Bluetooth on sleep.** Disconnect Bluetooth during sleep and restore it on wake only if Lusko turned it off.

## Install

Download the latest build from the [GitHub Releases](https://github.com/Solar-io/lusko/releases) page and drag Lusko into Applications. Builds are signed with a Developer ID and notarized.

Lusko checks the GitHub Releases of `Solar-io/lusko` for updates at launch and every 6 hours (Settings, About, "Check for updates automatically"; on by default). The check only tells you an update exists, with a macOS notification once per new version (click it to open Updates). The **Update** button in the panel, or **Download update** in Settings, downloads it from that release, verifies the size, checksum and signature, then installs and relaunches. Pre-release builds are off unless you turn on **Include pre-release builds**.

If you used this app under its earlier name, Mixer, Lusko copies its settings, data and saved keychain items on first launch and leaves the old data untouched. `mixer://` links still work alongside `lusko://`.

## Uninstall

Quit Lusko and run the script from a clone of this repository:

```sh
Tools/uninstall.sh --print   # list what would be removed, change nothing
Tools/uninstall.sh           # remove Lusko
```

It detaches the fan helper and login item, restores sleep and Space rearranging if Lusko had changed them, resets Lusko's permissions, and removes `Lusko.app` and `Lusko (Developer).app`, their preferences, saved state, caches, logs, Keychain items and `~/Library/Application Support/cloud.noet.lusko` (clipboard history, shelf files, Cloud Mount and AI settings). It also removes the closed-lid sudoers rule (asks for your password) unless another app that uses it is still installed. Files you mounted or saved elsewhere, such as the `~/Cloud` mount folder, are not touched.

Your Mixer data is left alone unless you ask: add `--also-mixer` to remove the old `Mixer.app` and its data too, or `--also-vorssaint` for Vorssaint. Without the script, move `Lusko.app` to the Trash and delete the same folders by hand.

## Private by default

Lusko is local-first, with no account, analytics or tracking. The network is touched only by things you can see: update checks, the speed test, Homebrew actions, optional online lyric lookup, currency rates in the Command Bar and JotCalc, the Downloader's daily engine update, features you set up yourself such as Cloud Mount, Downloader or an AI provider, and feedback you explicitly send. The full story is in the [privacy notes](docs/PRIVACY.md).

Permissions get the same treatment. Every one is optional, the app explains each in plain words, shows which features actually use it, and tells you when a permission you granted is no longer needed. See the [permissions guide](docs/PERMISSIONS.md) for which features need access and what remains available without it.

## What you need

- A Mac with Apple Silicon
- macOS 14 Sonoma or newer

### Build it yourself

```sh
git clone https://github.com/Solar-io/lusko.git && cd "$(basename Solar-io/lusko)" && ./build.sh --dev
```

That one command builds the separate "Lusko (Developer)" app into `build/`. Xcode Command Line Tools are the only requirement: no account, no secrets, no package manager. `./build.sh --dev --install` installs and launches it, and `./build.sh --test` runs the tests.

Signing is local. The first build creates a free, self-signed identity in its own keychain (`Tools/setup-signing.sh`) so macOS keeps your permission grants across rebuilds; if you have a Developer ID certificate, the build uses that instead. If neither is possible, it falls back to an ad-hoc signature and says so: the app runs, but macOS asks for Accessibility and Screen Recording again after each rebuild.

Optional pieces are built only when you ask for them, and the app tells you what is missing: the MEGA SDK for Cloud Mount's MEGA support (`git clone https://github.com/meganz/sdk.git Vendor/mega-sdk`, then `Tools/build-mega-sdk-macos.sh`), and the helper programs for Cloud Mount, Flash, Downloader and Strike (`Tools/lusko-*-helper.sh`, each pinned in `Vendor/`). Third-party licences are in [NOTICE](NOTICE) and `LICENSES/`.

The [contributing guide](CONTRIBUTING.md) covers the layout and conventions. The GPL covers the source, while the Lusko name, icon and look are covered by [TRADEMARKS.md](TRADEMARKS.md), so forks need their own identity.

## When something misbehaves

See [troubleshooting](docs/TROUBLESHOOTING.md) for launch problems, permissions and missing previews. To report a problem or an idea, choose **Report a Problem or Idea…** in the app: the report is redacted and nothing is sent unless you choose to. GitHub issues are off on this repository; [support](SUPPORT.md) has the details.

## Documentation

- [Privacy](docs/PRIVACY.md), what does and does not leave your Mac
- [Permissions](docs/PERMISSIONS.md), every macOS permission in plain words
- [Troubleshooting](docs/TROUBLESHOOTING.md), the common fixes
- [Contributing](CONTRIBUTING.md), build, layout and conventions
- [Support](SUPPORT.md), how to report a problem
- [Disclaimer](docs/DISCLAIMER.md), what Lusko does and does not promise
- [Notices](NOTICE), third-party licences
- [Security](SECURITY.md), how to report a vulnerability (email [security@lusko.io](mailto:security@lusko.io))

## Acknowledgements and license

Lusko is built on [Vorssaint](https://github.com/vorssaint/vorssaint-utils), copyright 2026 Vorssaint, and keeps its code under the same license. The Vorssaint app icon was designed by [@divisionseven](https://github.com/divisionseven); Lusko ships its own icon. Flash is inspired by balenaEtcher and contains none of its code.

The Network Analyzer is a port of the one in Nolvi (Apache-2.0). It looks up where a connection goes with [IP Geolocation by DB-IP](https://db-ip.com) (city and ASN Lite, CC BY 4.0) and draws it on a map from [Natural Earth](https://www.naturalearthdata.com) (public domain). The full notices ship in the app at `Contents/Resources/NetworkAnalyzer/NOTICES.txt`.

Lusko is licensed under the [GNU GPL, version 3 or later](LICENSE). The license covers the source code; the Lusko name, logo and look are covered separately in [TRADEMARKS.md](TRADEMARKS.md).
