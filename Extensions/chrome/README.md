# Download with Lusko (Chrome)

A Manifest V3 extension that sends the current page, a link, or a video to the Lusko app's
Downloader through `lusko://download?url=...`. Chrome only. No host permissions, no content
scripts, no network access: it only navigates a tab to the `lusko://` link.

## Load it unpacked

1. Open `chrome://extensions` and switch on **Developer mode**.
2. **Load unpacked** and pick this folder (`Extensions/chrome`).
3. Pin the toolbar button if you like. Right-click a link, a video or a page for **Download with Lusko**.

The Downloader must be installed in Lusko (hub > Downloader) and Lusko must be running or launchable.
The first time, Chrome asks whether to allow `lusko://` links; allow it.

## Pairing (skip Lusko's confirmation)

Without a token, Lusko asks "Download from a web page?" every time, because any web page can fire
`lusko://` links. To skip that for this browser:

1. Copy the token from Lusko (Downloader settings, "Browser extension token").
2. Extension options (right-click the toolbar button > Options): paste, **Save**.

The token is kept in this profile's `chrome.storage.local` and travels only inside the `lusko://`
link to the local app. **Make a new token** in Lusko ends every pairing.

## Build a zip / regenerate icons / test

    Extensions/chrome/build.sh                 # dist/lusko-chrome-<version>.zip
    node Extensions/chrome/make-icons.mjs      # rewrites icons/ (generated, no third-party art)
    Tests/LuskoChromeExtensionTests.sh         # node:test + manifest checks, no dependencies

## What was and was not checked

The URL-building logic and the manifest are covered by `node:test`. Loading the extension in Chrome
and clicking the button was not automated.
