// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The last step of "Uninstall completely", run by a detached shell once Lusko has quit.
// Quitting writes files again (collections.json, the log, preferences), and WebKit holds
// the websites' stored data until the process is gone, so only a sweep after that is final.

import Foundation

enum LuskoUninstallSweep {
    /// The nightly backup folder the person chose, read before the preferences go. Empty: the
    /// default one, which sits outside every folder removed here.
    static var keptBackups = ""

    /// Whether `folder` is, or contains, the backup folder, so it cannot be moved as one piece.
    static func holds(_ folder: String, backups: String) -> Bool {
        guard !backups.isEmpty else { return false }
        let outer = URL(fileURLWithPath: folder).resolvingSymlinksInPath().path
        let inner = URL(fileURLWithPath: backups).resolvingSymlinksInPath().path
        return inner == outer || inner.hasPrefix(outer + "/")
    }

    /// Arguments: the app bundle, the process to wait for, the bundle id, the home folder,
    /// the temporary folder and the chosen backup folder (may be empty).
    static let script = """
    #!/bin/sh
    APP="$1"; PID="$2"; ID="$3"; H="$4"; TMP="${5%/}"; KEEP="$6"
    while kill -0 "$PID" 2>/dev/null; do sleep 0.3; done
    TRASH="$H/.Trash"
    /bin/mkdir -p "$TRASH" 2>/dev/null || true
    real() { (cd "$1" 2>/dev/null && pwd -P); }
    [ -n "$KEEP" ] && KEEP="$(real "$KEEP")"
    holds() {
        [ -n "$KEEP" ] && [ -d "$1" ] || return 1
        R="$(real "$1")"
        case "$KEEP/" in "$R"/*) return 0 ;; esac
        return 1
    }
    # A reversible move under a free name, stepping around the backup folder.
    bin() {
        [ -e "$1" ] || return 0
        if holds "$1"; then
            HERE=0
            [ "$(real "$1")" = "$KEEP" ] && HERE=1
            for C in "$1"/* "$1"/.[!.]*; do
                [ -e "$C" ] || continue
                if [ -d "$C" ] && [ "$(real "$C")" = "$KEEP" ]; then continue; fi
                # The data folder itself was chosen: only the backups in it stay.
                if [ "$(real "$(dirname "$C")")" = "$KEEP" ]; then
                    case "$(basename "$C")" in "Lusko Backup "*) continue ;; esac
                fi
                bin "$C"
            done
            return 0
        fi
        BASE="$(basename "$1")"; DEST="$TRASH/$BASE"; n=2
        while [ -e "$DEST" ]; do DEST="$TRASH/$BASE $n"; n=$((n+1)); done
        /bin/mv "$1" "$DEST" 2>/dev/null
    }
    # Removed for good, unless a backup folder was put inside.
    wipe() {
        for W in "$@"; do
            if holds "$W"; then bin "$W"; else /bin/rm -rf "$W"; fi
        done
    }
    clear_data() {
        L="$H/Library"
        bin "$L/Application Support/$ID"
        [ "$H" = "$HOME" ] && /usr/bin/defaults delete "$ID" >/dev/null 2>&1
        wipe "$L/Preferences/$ID.plist" "$L/Saved Application State/$ID.savedState" \\
            "$L/Caches/$ID" "$L/HTTPStorages/$ID" "$L/HTTPStorages/$ID.binarycookies" \\
            "$L/WebKit/$ID" "$L/Cookies/$ID.binarycookies"
        [ -n "$TMP" ] && wipe "$TMP/VorssaintShelf/$ID"
        # The second folder and the logs belong to the release build only.
        if [ "$ID" = "cloud.noet.lusko" ]; then
            bin "$L/Application Support/Lusko"
            wipe "$L/Logs/Lusko"
        fi
    }
    BASE="$(basename "$APP")"
    DEST="$TRASH/$BASE"
    n=2
    while [ -e "$DEST" ]; do DEST="$TRASH/${BASE%.app} $n.app"; n=$((n+1)); done
    # Reversible move to the Trash. If a direct move fails, ask Finder to do
    # the same Trash operation so it can present the standard admin prompt.
    if ! /bin/mv "$APP" "$DEST" 2>/dev/null; then
        /usr/bin/osascript - "$APP" <<'APPLESCRIPT'
    on run argv
        tell application "Finder" to delete POSIX file (item 1 of argv)
    end run
    APPLESCRIPT
    fi
    if [ -d "$APP" ]; then
        /usr/bin/open "$APP" 2>/dev/null
    elif [ -n "$ID" ] && [ -n "$H" ]; then
        # WebKit's helper processes finish after the app does and can write the website
        # data back, so clear again for a few seconds.
        for PASS in 1 2 3 4 5 6 7 8; do sleep 1; clear_data; done
    fi
    /bin/rm -f "$0"
    """
}
