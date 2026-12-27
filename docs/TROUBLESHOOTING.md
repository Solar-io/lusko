# Troubleshooting

A quick guide to the snags people hit most. If none of it helps, jump to [reporting a useful bug](#reporting-a-useful-bug) at the end.

The permission and uninstall commands below all point at Lusko's bundle identifier, `cloud.noet.lusko`.

## Logs and crash reports

- **Settings > Advanced** shows Lusko's log, with Copy and Save. It includes Cloud Mount's and Flash's own logs. The home folder and email addresses are removed, but read it before you share it.
- The files are in `~/Library/Logs/Lusko/`. Cloud Mount's is `~/Library/Application Support/cloud.noet.lusko/cloud/logs/rcd.log`.
- macOS keeps crash reports in `~/Library/Logs/DiagnosticReports/`; Lusko's start with `Lusko`. The Console app lists them.

A build you made from source cannot send reports from inside the app. Save the log and send it with your report another way.

## Start clean, or restore a backup

- **Back up:** Settings > Advanced > Export. The page lists what the file leaves out. One-time codes have their own encrypted export on their page. The file is not encrypted, so keep it private.
- **Start clean:** Settings > Advanced > Reset Lusko. Its folders, with your JotCalc sheets, go to the Trash. Permissions, Keychain items and your backup folder stay.
- **Restore:** Settings > Advanced > Import, then pick the file. Nightly backups are in `~/Library/Application Support/Lusko Backups/` unless you chose another folder. Clips you deleted or cleared since are no longer in them ([Privacy](PRIVACY.md#clipboard-text-in-settings-backups)).

## Go back after an update

Before an update Lusko saves your settings, your small data files and the version you are running.

- **Where:** Settings > About > Updates > **Go back to (version)**. The button shows only when a saved version exists.
- **If Lusko will not start:** open it again, or hold Option while opening it. After a start that did not finish, Lusko offers to go back before it reads any data.
- **What happens:** the old version and its data return. Anything entered or changed in Lusko since the update is gone from the app; the newer app and data go to the Trash. Recordings, saved passwords, cloud drive settings and downloaded models stay as they are now. Clips you deleted, or that expired, since the update do not come back.
- Disconnect cloud drives in Cloud Mount first.
- After going back, Lusko no longer offers that build by itself. **Check for updates** still shows it.
- Copies you drag into Applications by hand are not backed up.
- **The disk is full:** an update needs room for the download, the new app and the backup. The message says how much; free that much and try again.

## The app will not open

Official Lusko builds are signed with an Apple Developer ID and notarized, so they open with no security warning.

If you built the app yourself or grabbed an unofficial copy, macOS Gatekeeper may stop it on the first launch. To open it anyway, do one of these.

1. Right click, or Control click, Lusko in Applications, choose Open, and confirm.
2. Or open System Settings, Privacy and Security, find the note about Lusko being blocked, and click Open Anyway.

Lusko lives in the menu bar, so once it starts, look for its icon up there rather than in the Dock.

## A feature does nothing, or a permission will not stick

Most features lean on a macOS permission, which the [permissions guide](PERMISSIONS.md) lays out. When something does nothing, walk through this.

1. Open System Settings, Privacy and Security.
2. Find the permission the feature needs and make sure Lusko is listed and switched on.
3. If it is listed and still quiet, toggle it off and back on.

Lusko keeps an eye on Accessibility and Screen Recording, so features tend to wake up within a second or two of a grant, with no relaunch needed.

### Accessibility

This one powers the scroll direction inverter, Window Layout, the switcher, Dock Preview, Finder cut and paste and quit on close. If they do nothing, open System Settings, Privacy and Security, Accessibility and confirm Lusko is switched on. If you rebuilt the app yourself, its signature can shift and macOS may treat it as a different app, so remove the old Lusko entry with the minus button and grant it again. For steady local signing while you develop, see the [contributing guide](../CONTRIBUTING.md).

### Screen Recording

This one feeds window titles and thumbnails in the switcher and Dock Preview. If previews fall back to app icons or Dock Preview stays unavailable, switch Lusko on in System Settings, Privacy and Security, Screen Recording. macOS may ask you to quit and reopen the app after you grant it.

### System Audio Recording

This permission is used by the mixer, the optional live equalizer and system audio capture for recordings. If a feature asks for it, open System Settings, Privacy and Security, Screen and System Audio Recording, and switch Lusko on. See the [permissions guide](PERMISSIONS.md#system-audio-recording) for what each feature does with the audio.

### Automation

Finder cut and paste, the uninstaller and Homebrew's Terminal handoff may ask for Automation. If a Finder move or Terminal handoff does nothing after a denial, open System Settings, Privacy and Security, Automation, and allow Lusko for the app it needs to control.

## Clipboard history does not copy or paste

First check whether a fresh copy appears in history. History must be enabled,
and copies from excluded apps or marked as concealed are not saved. Compare
copy-only followed by Command-V with automatic paste. If only automatic paste
fails, check Accessibility and the app that should receive the paste.

A failed history copy sounds the system alert and does not trigger automatic
paste. A request also fails after five seconds, or if another history copy is
still pending. Expired requests that have not started are skipped. A write
already in progress can still change the clipboard; it cannot be rolled back.

If another app stops answering a clipboard read, history waits for that read
to end instead of adding more reads behind it. The deadline does not unblock
macOS. If copying fresh text does not restore history, quit and reopen the
source app and Lusko. Include the source app and macOS version in a report;
do not include private clipboard content.

## Homebrew and your shell startup files

Homebrew inside Lusko uses the proxy and `HOMEBREW_*` settings your shell
exports, so it reaches the same servers as Terminal. To find them, Lusko
starts your login shell once per launch, the way Terminal does, which reads
`~/.zprofile` and `~/.zshrc`. Because Lusko starts it, a startup file that
reads a protected folder asks for access in Lusko's name.

During that run `VORSSAINT_RESOLVING_ENVIRONMENT` is set to `1`. A startup file
can check it to skip work that only makes sense in a terminal window, such as
starting a multiplexer or a slow prompt:

```sh
[[ -n $VORSSAINT_RESOLVING_ENVIRONMENT ]] && return
```

## Resetting permissions

To wipe Lusko's granted permissions and let macOS ask again from scratch, pick one of these.

- **From the app.** Settings under Advanced has a reset that clears every permission you granted, the login item and the closed lid rule, while leaving the app installed.
- **From Terminal.** Reset all of Lusko's privacy permissions at once.

  ```sh
  tccutil reset All cloud.noet.lusko
  ```

  Or reset a single kind, for example.

  ```sh
  tccutil reset Accessibility cloud.noet.lusko
  tccutil reset ScreenCapture cloud.noet.lusko
  ```

  A self-built Developer variant has its own grants under
  `cloud.noet.lusko.dev`. Resetting is the way out when System Settings
  shows the permission as granted but the app disagrees — that happens when a
  grant was given to an earlier ad-hoc build whose signature no longer matches.

## Clean uninstall

Run `Tools/uninstall.sh` (add `--print` first to see what it would remove). It removes Lusko and its state, and leaves the older Mixer app and Vorssaint alone unless you pass `--also-mixer` or `--also-vorssaint`. By hand: quit Lusko, drag it from Applications to the Trash, then clear its permissions. Its saved data is in `~/Library/Application Support/cloud.noet.lusko`.

```sh
tccutil reset All cloud.noet.lusko
```

## Reporting a useful bug

A clear report gets fixed faster. Try to include the following.

- **What you did**, what you expected, and what actually happened.
- **Your versions**, both the Lusko version from Settings under About and your macOS version.
- **Steps to reproduce**, as specific as you can make them.
- **A screenshot or short screen recording**, when the issue is something you can see.

If you have a build from source, the self test prints a quick health summary that is handy to paste in.

```sh
./build/LuskoDeveloper --selftest   # a --dev build; a release build is ./build/Lusko
```

Send it with **Report a Problem or Idea…** from the Lusko menu bar icon or the app menu, and see [support](../SUPPORT.md) for every way to get help.
