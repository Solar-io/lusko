#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Vorssaint

# Cleanly removes Lusko and every piece of system state it created: the fan
# helper daemon, the login item, TCC permissions, preferences, saved state,
# the app's own data folder, its Keychain items (Cloud Mount, AI provider and
# MEGA secrets; one-time code keys stay unless asked) and (if present) the password-free closed-lid sudoers rule.
# Leaves no dead entries behind. The developer build, "Lusko (Developer)", is
# removed along with the release app.
#
#   Tools/uninstall.sh [--print] [--also-mixer] [--also-vorssaint] [--include-otp-secrets]
#
#   --print            List what would be removed and change nothing.
#   --also-mixer       Also remove the pre-rename Mixer app and its data.
#                      Lusko copies Mixer's data on first launch and leaves
#                      the original alone, so this is the only way it goes.
#   --also-vorssaint   Also remove Vorssaint (and "Vorssaint Utils") and its data.
#   --include-otp-secrets
#                      Also delete the one-time code keys from the Keychain.
#                      Without it they stay: they may be the only copy of a
#                      key, and losing one can lock you out of an account.
#
# Mixer and Vorssaint are left strictly alone without their flag.
set -uo pipefail

APPS_DIR="${UNINSTALL_APPLICATIONS_DIR:-/Applications}"
SUDOERS_DIR="${UNINSTALL_SUDOERS_DIR:-/etc/sudoers.d}"

DRY=0
ALSO_MIXER=0
ALSO_VORSSAINT=0
INCLUDE_OTP=0
for arg in "$@"; do
    case "$arg" in
        --print|--dry-run) DRY=1 ;;
        --also-mixer) ALSO_MIXER=1 ;;
        --also-vorssaint) ALSO_VORSSAINT=1 ;;
        --include-otp-secrets) INCLUDE_OTP=1 ;;
        -h|--help) sed -n '/^# Cleanly/,/^# Mixer and Vorssaint are left/{ s/^# \{0,1\}//; p; }' "$0"; exit 0 ;;
        *) print -u2 "Unknown option: $arg (try --help)"; exit 2 ;;
    esac
done

# Every app this script knows about: group|bundle id|app folder|executable.
# The group decides what a flag may touch. Lusko is always in scope; Mixer and
# Vorssaint only with their flag. The Vorssaint rows are upstream's names,
# including its pre-rename "Vorssaint Utils".
identity_table() {
    print -r -- 'lusko|cloud.noet.lusko|Lusko.app|Lusko'
    print -r -- 'lusko|cloud.noet.lusko.dev|Lusko (Developer).app|LuskoDeveloper'
    print -r -- 'mixer|cloud.noet.mixer|Mixer.app|Mixer'
    print -r -- 'mixer|cloud.noet.mixer.dev|Mixer (Developer).app|MixerDeveloper'
    print -r -- 'vorssaint|com.vorssaint.utils|Vorssaint.app|Vorssaint'
    print -r -- 'vorssaint|com.vorssaint.utils|Vorssaint Utils.app|VorssaintUtils'
    print -r -- 'vorssaint|com.vorssaint.utils.dev|Vorssaint (Developer).app|VorssaintDeveloper'
}

# The groups this run may touch, one per line.
selected_groups() {
    print lusko
    (( ALSO_MIXER )) && print mixer
    (( ALSO_VORSSAINT )) && print vorssaint
    return 0
}

# The table rows for the selected groups, or with `all` as the first argument
# every row (used to ask what stays installed).
selected_rows() {
    local group bundle app exec
    local groups=" ${(j: :)${(@f)$(selected_groups)}} "
    identity_table | while IFS='|' read -r group bundle app exec; do
        [[ "${1:-}" == all || "$groups" == *" $group "* ]] && print -r -- "$group|$bundle|$app|$exec"
    done
    return 0
}

# Extra folders and files a group keeps outside its bundle-id names.
group_extra_paths() {
    case "$1" in
        lusko) print -r -- "$HOME/Library/Application Support/Lusko"
               print -r -- "$HOME/Library/Logs/Lusko"
               print -r -- "$HOME/Library/Logs/LuskoDeveloper-signals.log" ;;
        mixer) print -r -- "$HOME/Library/Application Support/Mixer"
               print -r -- "$HOME/Library/Logs/Mixer"
               print -r -- "$HOME/Library/Logs/MixerDeveloper-signals.log" ;;
    esac
    return 0
}

# Everything one bundle id keeps on disk, one path per line, existing or not.
# The ByHost files are matched by glob, so the caller handles those.
bundle_paths() {
    local id=$1
    print -r -- "$HOME/Library/Preferences/$id.plist"
    print -r -- "$HOME/Library/Saved Application State/$id.savedState"
    # Clipboard history, shelf files, captures, configuration and the share
    # delete tokens live here; the in-app uninstall takes them, so this path
    # must not keep them.
    print -r -- "$HOME/Library/Application Support/$id"
    print -r -- "$HOME/Library/Caches/$id"
    # Written by URLSession on the app's behalf, so they exist without the app
    # ever naming the path; `defaults delete` does not reach them either.
    print -r -- "$HOME/Library/HTTPStorages/$id"
    print -r -- "$HOME/Library/HTTPStorages/$id.binarycookies"
    print -r -- "$HOME/Library/WebKit/$id"
    print -r -- "$HOME/Library/Cookies/$id.binarycookies"
    # The file shelf's scratch folder under the per-user temporary directory.
    print -r -- "${${TMPDIR:-/tmp}%/}/VorssaintShelf/$id"
}

# The Keychain services a bundle id owns: Cloud Mount, the AI provider and MEGA.
bundle_keychain_services() {
    case "$1" in
        cloud.noet.*) print -r -- "$1.cloud"; print -r -- "$1.ai"; print -r -- "$1.mega" ;;
    esac
    return 0
}

# The one-time code service of a bundle (WPO-OTP D8). It holds 2FA seeds that may exist
# nowhere else, so it is NOT in the list above and goes only with --include-otp-secrets.
bundle_otp_services() {
    (( INCLUDE_OTP )) || return 0
    case "$1" in
        cloud.noet.*) print -r -- "$1.otp" ;;
    esac
    return 0
}

# The launchd label of the fan helper a bundle registers. Release Lusko and
# Mixer still carry the label of the daemon plist they ship, which is
# upstream's, so it is shared with Vorssaint. The developer builds are named
# after their own bundle.
fan_label() {
    case "$1" in
        cloud.noet.lusko|cloud.noet.mixer|com.vorssaint.utils) print -r -- "com.vorssaint.utils.fan-control" ;;
        *) print -r -- "$1.fan-control" ;;
    esac
}

# A path may only be removed when it sits below the user's Library, the
# temporary folder or the applications folder, and names one of this script's
# identities. Anything else is refused.
safe_path() {
    local target=$1 root
    [[ "$target" != *..* ]] || return 1
    for root in "$HOME/Library" "${TMPDIR:-/tmp}" "$APPS_DIR"; do
        [[ -n "$root" && "$target" == "${root%/}"/?* ]] || continue
        # Matched below the root only, so a user or folder named Lusko does not widen it.
        [[ "${target#${root%/}/}" == *(Lusko|Mixer|Vorssaint|cloud.noet.lusko|cloud.noet.mixer|com.vorssaint)* ]] && return 0
    done
    return 1
}

# Removes one path, or in --print mode only names it when it exists.
remove_path() {
    local target=$1
    [[ -e "$target" || -L "$target" ]] || return 0
    safe_path "$target" || { print -u2 "Refusing to remove $target"; return 0; }
    if (( DRY )); then print -r -- "  would remove $target"; else rm -rf -- "$target"; fi
    return 0
}

# A readable domain with a missing key is different from a failed read. Export
# the whole domain first, including an empty dictionary when it does not exist.
spaces_read_domain() {
    local snapshot
    snapshot="$(defaults export "$1" - 2>/dev/null)" || return 1
    /usr/bin/plutil -lint -s - <<< "$snapshot" >/dev/null 2>&1 || return 1
    print -r -- "$snapshot"
}

spaces_recovery_value() {
    local snapshot=$1 key=$2 kind value
    kind="$(/usr/bin/plutil -type "$key" - <<< "$snapshot" 2>/dev/null)" || return 0
    [[ "$kind" == string ]] || return 1
    value="$(/usr/bin/plutil -extract "$key" raw -o - - <<< "$snapshot" 2>/dev/null)" || return 1
    [[ -n "$value" ]] || return 1
    print -r -- "$value"
}

spaces_dock_preference() {
    local snapshot kind value
    snapshot="$(spaces_read_domain com.apple.dock)" || { print unknown; return; }
    kind="$(/usr/bin/plutil -type mru-spaces - <<< "$snapshot" 2>/dev/null)" || return 0
    value="$(/usr/bin/plutil -extract mru-spaces raw -o - - <<< "$snapshot" 2>/dev/null)" \
        || { print unknown; return; }
    case "$kind:$value" in
        bool:false|integer:0) print 0 ;;
        bool:true|integer:1) print 1 ;;
        *) print unknown ;;
    esac
}

spaces_dock_pid() {
    local pids result
    if pids="$(pgrep -x -U "$UID" Dock 2>/dev/null)"; then
        [[ -n "$pids" ]] && print -r -- "${pids%%$'\n'*}" || print unknown
    else
        result=$?
        [[ "$result" == 1 ]] || print unknown
    fi
    return 0
}

# What fixed Space order still owes, from the restore
# marker, the journal of a restart the Dock still owes, the Dock's mru-spaces
# value and the running Dock's process: "stuck" while rearranging is still off,
# "unloaded" while it is back on but the Dock keeps a fixed order until it
# restarts, and nothing when settled. The owed restart counts on its own,
# because the marker is gone once the setting is back. The journal counts only
# while the same Dock process runs and the preference still reads as written:
# a Dock that restarted since has read it, and any other value is a later
# change the Dock applied itself. An "off" marker owes nothing: rearranging was
# already off when the feature turned on, so it is the user's own. An
# inconclusive read is unknown while recovery is recorded, never absent.
spaces_leftover() {
    local owed=$1 journal=$2 preference=$3 dock_pid=$4
    local journal_pid journal_runs journal_wrote reads=""
    [[ ( -z "$owed" || "$owed" == off ) && -z "$journal" ]] && return 0
    case "$owed" in
        ""|absent|on|off) ;;
        *) print unknown; return ;;
    esac
    if [[ "$preference" == unknown || ( -n "$journal" && "$dock_pid" == unknown ) ]]; then
        print unknown
        return
    fi
    read -r journal_pid journal_runs journal_wrote <<< "$journal"
    if [[ -n "$journal" ]]; then
        if [[ "$journal_pid" != <-> || "$journal_runs" != (fixed|rearranging) || -z "$journal_wrote" ]]; then
            print unknown
            return
        fi
        local written
        for written in ${=journal_wrote}; do
            case "$written" in
                absent|on|off) ;;
                *) print unknown; return ;;
            esac
        done
    fi
    case "$preference" in
        0) reads=off ;;
        1) reads=on ;;
        "") reads=absent ;;
        *) print unknown; return ;;
    esac
    if [[ -n "$owed" && "$owed" != off && "$preference" == "0" ]]; then
        print stuck
    elif [[ "$journal_runs" == fixed && "$preference" != "0" && -n "$dock_pid" && "$journal_pid" == "$dock_pid"
            && " $journal_wrote " == *" $reads "* ]]; then
        print unloaded
    fi
}

spaces_removal_state() {
    local owed=$1 journal=$2
    [[ ( -z "$owed" || "$owed" == off ) && -z "$journal" ]] && return 0
    spaces_leftover "$owed" "$journal" "$(spaces_dock_preference)" "$(spaces_dock_pid)"
}


group_selected() { [[ " ${(j: :)${(@f)$(selected_groups)}} " == *" $1 "* ]]; }

# Whether an app this run leaves alone is still installed and could rely on
# the same system state. With `shared` only apps that use the shared fan
# helper label count.
other_apps_remain() {
    local row group bundle app exec
    for row in "${(@f)$(selected_rows all)}"; do
        IFS='|' read -r group bundle app exec <<< "$row"
        group_selected "$group" && continue
        [[ "${1:-}" == shared && "$(fan_label "$bundle")" != com.vorssaint.utils.fan-control ]] && continue
        [[ -d "$APPS_DIR/$app" ]] && return 0
    done
    return 1
}

# Whether anything of this bundle is on the machine, for --print to stay short.
bundle_present() {
    local id=$1 row group bundle app exec
    for row in "${(@f)$(selected_rows)}"; do
        IFS='|' read -r group bundle app exec <<< "$row"
        [[ "$bundle" == "$id" && -d "$APPS_DIR/$app" ]] && return 0
    done
    defaults read "$id" >/dev/null 2>&1 && return 0
    [[ -e "$HOME/Library/Application Support/$id" ]]
}

rows=("${(@f)$(selected_rows)}")
typeset -U bundles
bundles=()
names=(Lusko)
group_selected mixer && names+=(Mixer)
group_selected vorssaint && names+=(Vorssaint)
NAME="${(j:, :)names}"
for row in $rows; do
    IFS='|' read -r group bundle app exec <<< "$row"
    bundles+=("$bundle")
done

if (( DRY )); then
    echo "Would remove $NAME (nothing is changed with --print):"
else
    echo "▸ Quitting…"
    for row in $rows; do
        IFS='|' read -r group bundle app exec <<< "$row"
        pkill -x "$exec" 2>/dev/null || true
    done
    sleep 0.5
fi

# Detach from the system from inside whichever bundle still exists: unregisters
# the login item (no BTM tombstone), restores normal sleep and puts back Space
# rearranging.
# The fan helper's registration lives in the system, not in the bundle, so
# deleting the app below cannot reach it. Only the binary can drop it, and the
# check after the loop settles what its absence or failure left behind.
typeset -A ran_app ran_ok
detached=1
for row in $rows; do
    IFS='|' read -r group bundle app exec <<< "$row"
    candidate="$APPS_DIR/$app/Contents/MacOS/$exec"
    [[ -x "$candidate" ]] || continue
    (( ${ran_app[$bundle]:-0} )) && continue
    ran_app[$bundle]=1
    if (( DRY )); then
        echo "  would run \"$candidate\" --uninstall (fan helper, login item, sleep, Space rearranging)"
        continue
    fi
    echo "▸ Detaching the fan helper and login item, restoring sleep and Space rearranging ($bundle)…"
    "$candidate" --uninstall && ran_ok[$bundle]=1
done
# A bundle whose binary did not run cleanly cannot tell a failed unregister
# from no binary having run, and the second is ordinary: an app trashed by
# hand, then this script for the rest. It also cannot see a daemon that went
# despite a reported failure. launchctl settles both without sudo, and still
# finds a registration held back for a pending fan recovery, which is the one
# case that must keep warning. The release apps share one label with
# Vorssaint, so while one of those stays installed a registration under it
# may be that app's, and is not counted against this run.
if (( ! DRY )); then
    detached=0
    for bundle in $bundles; do
        (( ${ran_ok[$bundle]:-0} )) && continue
        label="$(fan_label "$bundle")"
        [[ "$label" == com.vorssaint.utils.fan-control ]] && other_apps_remain shared && continue
        launchctl print "system/$label" >/dev/null 2>&1
        # 113 is "no such service", the only answer that proves absence. Any other
        # failure means launchctl could not tell us, and warning then is the honest
        # side of a check that exists to stop this script claiming what it cannot see.
        (( $? == 113 )) || detached=1
    done
fi

# Whether the closed-lid feature is the reason sleep is off. Read here because
# the preferences that hold it are deleted a few lines below, and without it a
# check on the setting alone would blame the app for a `pmset disablesleep 1`
# that somebody else, or the user, had set.
sleep_was_ours=0
for bundle in $bundles; do
    [[ "$(defaults read "$bundle" vorssDisabledSleep 2>/dev/null)" == "1" ]] && sleep_was_ours=1
done

# Whether Space rearranging is still owed back. `--uninstall` clears this
# marker once the setting is back, so one still here means that restore failed
# or never ran (an app trashed by hand). It is read here for the same reason
# as the sleep flag above. Every bundle is read before anything is removed.
typeset -A spaces_owed_for spaces_journal_for
if (( ! DRY )); then
# SPACES PREFLIGHT BEGIN
for BUNDLE in $bundles; do
    if ! spaces_snapshot="$(spaces_read_domain "$BUNDLE")" \
        || ! spaces_owed="$(spaces_recovery_value "$spaces_snapshot" spacesOrderRestore)" \
        || ! spaces_journal="$(spaces_recovery_value "$spaces_snapshot" spacesOrderRestartPending)"; then
        print -u2 "Could not read Space arrangement recovery. The app and its preferences were kept."
        print -u2 "Try uninstalling again when the preferences can be read."
        exit 1
    fi
    spaces_owed_for[$BUNDLE]="$spaces_owed"
    spaces_journal_for[$BUNDLE]="$spaces_journal"
    spaces_before_removal="$(spaces_removal_state "$spaces_owed" "$spaces_journal")"
    # Keeping the app only helps while it is still here to try again. An app
    # already trashed by hand cannot restore anything, so the removal goes on and
    # the warnings below say how to put rearranging back.
    if [[ -n "$spaces_before_removal" ]] && (( ${ran_app[$BUNDLE]:-0} )); then
        case "$spaces_before_removal" in
            stuck) print -u2 "Space rearranging has not been restored." ;;
            unloaded) print -u2 "The Dock has not loaded the restored Space arrangement yet." ;;
            *) print -u2 "Could not confirm that Space rearranging was restored." ;;
        esac
        print -u2 "The app and its recovery preferences were kept. Try uninstalling again."
        exit 1
    fi
done
# SPACES PREFLIGHT END
fi

if (( DRY )); then
    for bundle in $bundles; do
        bundle_present "$bundle" && echo "  would reset permissions (Accessibility, Screen Recording, ...) for $bundle"
    done
else
    echo "▸ Resetting permissions (Accessibility, Screen Recording)…"
    for bundle in $bundles; do
        tccutil reset All "$bundle" >/dev/null 2>&1 || true
    done
fi

(( DRY )) || echo "▸ Removing app, preferences, saved state and stored data (clipboard history, shelf files, share links)…"
for row in $rows; do
    IFS='|' read -r group bundle app exec <<< "$row"
    remove_path "$APPS_DIR/$app"
done
for bundle in $bundles; do
    if (( DRY )); then
        defaults read "$bundle" >/dev/null 2>&1 && echo "  would delete preferences domain $bundle"
    else
        defaults delete "$bundle" >/dev/null 2>&1 || true
    fi
    for target in "${(@f)$(bundle_paths "$bundle")}"; do
        remove_path "$target"
    done
    # `defaults delete` does not reach ByHost. The (N) qualifier is load-bearing:
    # without it zsh aborts the command on an unmatched pattern, which is the
    # ordinary case, and prints an error over a successful uninstall.
    for target in "$HOME/Library/Preferences/ByHost/$bundle".*.plist(N); do
        remove_path "$target"
    done
    # Cloud Mount, AI provider and MEGA secrets. Each service can hold several
    # accounts and each delete takes one, so it repeats until none is left.
    for service in "${(@f)$(bundle_keychain_services "$bundle")}" "${(@f)$(bundle_otp_services "$bundle")}"; do
        [[ -n "$service" ]] || continue
        if (( DRY )); then
            security find-generic-password -s "$service" >/dev/null 2>&1 \
                && echo "  would delete Keychain items for service $service"
        else
            attempts=0
            while (( attempts++ < 100 )) && security delete-generic-password -s "$service" >/dev/null 2>&1; do :; done
        fi
    done
done
if (( ! INCLUDE_OTP )); then
    echo "▸ Keeping your one-time code keys in the Keychain (--include-otp-secrets deletes them)."
fi
for group in "${(@f)$(selected_groups)}"; do
    for target in "${(@f)$(group_extra_paths "$group")}"; do
        [[ -n "$target" ]] && remove_path "$target"
    done
done

# The closed-lid rule under its current name and the two earlier ones, the
# same files the app looks for. Each path is checked on its own. zsh passes an
# unquoted string to a command as a single word, and one `ls` over all three
# fails as soon as any of them is missing. The rule is shared by every app that
# has the closed-lid feature, so it stays while one of the others is installed.
RULES=(/etc/sudoers.d/vorssaint-clamshell /etc/sudoers.d/vorssaint-utils-clamshell /etc/sudoers.d/vorss-clamshell)
found_rules=()
for rule in "${RULES[@]}"; do
    rule="$SUDOERS_DIR${rule#/etc/sudoers.d}"
    [[ -e "$rule" ]] && found_rules+=("$rule")
done
if (( ${#found_rules} )); then
    if other_apps_remain; then
        echo "▸ Keeping the closed-lid sudoers rule: another app that uses it is still installed."
    elif (( DRY )); then
        echo "  would remove the closed-lid sudoers rule (asks for your admin password): ${found_rules[*]}"
    else
        echo "▸ Removing closed-lid sudoers rule (asks for your admin password)…"
        osascript -e "do shell script \"rm -f $found_rules\" with administrator privileges with prompt \"Lusko uninstaller\"" || true
    fi
fi

if (( DRY )); then
    echo "Nothing was changed."
    exit 0
fi

# `--uninstall` restores sleep, but it runs before the app has an
# NSApplication and so cannot raise the password dialog the in-app uninstall
# falls back to. A restore that needed one therefore reaches here as a setting
# still switched on. `pmset -g` reads it without sudo, and this is the only
# warning anyone will get: the app that knew the setting was its doing has
# just been removed.
sleep_stuck=0
sleep_unknown=0
if (( sleep_was_ours )); then
    sleep_state="$(pmset -g 2>/dev/null | awk '/SleepDisabled/ { print $2 }')"
    # "0" is the only answer that proves sleep came back, and "1" the only one
    # that proves it did not. Anything else is pmset not answering: it must not
    # pass as success, and it must not be reported as a failed restore either.
    if [[ "$sleep_state" == "1" ]]; then
        sleep_stuck=1
    elif [[ "$sleep_state" != "0" ]]; then
        sleep_unknown=1
    fi
fi

# With the marker gone, nothing will ever put Space rearranging back, so this
# is the only warning anyone will get. Only a 0 proves it is still off: a
# missing key is the system default, which rearranges. This only reads the
# Dock's preference; changing it is left to the user.
spaces_stuck=0
spaces_unloaded=0
spaces_unknown=0
for bundle in $bundles; do
    case "$(spaces_removal_state "${spaces_owed_for[$bundle]:-}" "${spaces_journal_for[$bundle]:-}")" in
        stuck) spaces_stuck=1 ;;
        unloaded) spaces_unloaded=1 ;;
        unknown) spaces_unknown=1 ;;
    esac
done

if (( detached == 0 && sleep_stuck == 0 && sleep_unknown == 0 && spaces_stuck == 0 && spaces_unloaded == 0 && spaces_unknown == 0 )); then
    echo "✓ $NAME fully removed."
    exit 0
fi
if (( detached )); then
    echo "⚠ $NAME removed, but its fan helper is still registered with the system." >&2
    echo "  Reinstall the app, then use Settings › Advanced to uninstall from inside the app." >&2
fi
if (( sleep_stuck )); then
    echo "⚠ $NAME removed, but this Mac still has sleep switched off." >&2
    echo "  Closed-lid mode disabled it, and restoring it needed a password this script could not ask for." >&2
    echo "  Put it back with: sudo pmset disablesleep 0" >&2
fi
if (( sleep_unknown )); then
    echo "⚠ $NAME removed, but whether sleep came back could not be read." >&2
    echo "  Closed-lid mode had switched it off. Check with: pmset -g | grep SleepDisabled" >&2
    echo "  If that reads 1, put it back with: sudo pmset disablesleep 0" >&2
fi
if (( spaces_stuck )); then
    echo "⚠ $NAME removed, but Spaces are still kept in a fixed order." >&2
    echo "  Fixed Space order had turned rearranging off, and it was not put back." >&2
    echo "  Turn it back on in System Settings › Desktop & Dock with" >&2
    echo "  \"Automatically rearrange Spaces based on most recent use\"." >&2
fi
if (( spaces_unloaded )); then
    echo "⚠ $NAME removed, but the Dock still keeps Spaces in a fixed order." >&2
    echo "  Space rearranging was put back on, and the Dock reads it when it restarts." >&2
    echo "  Log out and back in to finish." >&2
fi
if (( spaces_unknown )); then
    print -u2 "$NAME removed, but whether Space rearranging was restored could not be confirmed."
    print -u2 "Check Automatically rearrange Spaces based on most recent use in System Settings."
fi
exit 1
