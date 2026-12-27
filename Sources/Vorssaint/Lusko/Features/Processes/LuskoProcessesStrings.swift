// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Processes: the user-visible strings. English only, ours (the LuskoStrings pattern: Lusko features keep their
// strings out of upstream's thirteen language files). TEST-LINKED.

import Foundation

enum LuskoProcessesStrings {
    static let title = "Processes"
    static let summary = "See how much memory each app really uses, with all of its helper processes added together, and where each process starts from."
    static let windowTitle = "Processes"
    static let openWindow = "Open Processes…"
    static let macOSGroup = "macOS"

    // MARK: Header

    static let memoryUsed = "Memory used"
    static let appMemory = "App"
    static let wiredMemory = "Wired"
    static let compressedMemory = "Compressed"
    static let tagStorage = "Tag storage"
    static let tagStorageNote = "Memory the chip reserves for memory tagging. macOS counts it in Memory used, though it belongs to no app."
    static let heldByNoProcess = "In no process"
    static func heldByNoProcessNote(_ size: String) -> String {
        "At least \(size) of App and Compressed memory is not in any process's footprint. It is memory macOS counts as in use that no app is charged for, such as graphics and shared buffers, or pages apps freed that macOS has not taken back yet. Quitting apps may not free it."
    }
    static let cachedFiles = "Cached files"
    static let swapUsed = "Swap used"
    static let processesTotal = "All processes"
    static let wiredNote = "Wired memory belongs to the system, not to any process. Quitting apps does not free it."
    static let cachedNote = "Cached files are not counted as used and are given back when an app needs them."
    static func ofTotal(_ used: String, _ total: String) -> String { "\(used) of \(total)" }
    static func processCountLine(_ count: Int, unreadable: Int, approximate: Int) -> String {
        var line = count == 1 ? "1 process" : "\(count) processes"
        if unreadable > 0 { line += ", \(unreadable) not readable" }
        if approximate > 0 { line += ", \(approximate) approximate" }
        return line
    }
    static let approximateNote = "Memory for other users' processes is approximate: the system tool that reports it did not answer."
    static let launchdNote = "Where processes start from could not be read, so only parent processes are shown."

    // MARK: Table

    static let columnName = "Name"
    static let columnMemory = "Memory"
    static let columnCPU = "CPU"
    static let columnGPU = "GPU"
    static let cpuHelp = "Percent of one core over the last refresh; a busy multithreaded app can pass 100%."
    static let gpuHelp = "Share of GPU time over the last refresh (needs two refreshes after opening)."
    static let noReading = "\u{2013}"
    static let columnShare = "% of RAM"
    static let columnProcesses = "Processes"
    static let columnOrigin = "Starts from"
    static let columnUser = "User"
    static let searchPrompt = "Search by name, path or launchd label"
    static let flatToggle = "Flat"
    static let flatHelp = "Show every process as its own row instead of grouping them by app."
    static let filterAll = "All"
    static let filterApps = "Apps"
    static let filterBackground = "Background"
    static let filterMacOS = "macOS"
    static let loading = "Reading processes…"
    static let nothingMatches = "No processes match."
    static let youUser = "You"
    static let rootUser = "root"
    static func otherUser(_ uid: UInt32) -> String { "uid \(uid)" }
    static func processCountCell(_ count: Int) -> String { "\(count)" }
    static let unreadableMemory = "n/a"
    static func approximateMemory(_ text: String) -> String { "≈ \(text)" }

    // MARK: Origin

    static func originShort(_ origin: LuskoProcessOrigin) -> String {
        switch origin.kind {
        case .app: return "App"
        case .launchAgent: return origin.location == .apple ? "Apple agent" : "LaunchAgent"
        case .launchDaemon: return origin.location == .apple ? "Apple daemon" : "LaunchDaemon"
        case .registeredByApp: return origin.appName.map { "Item of \($0)" } ?? "Background item"
        case .systemExtension: return "System extension"
        case .child: return origin.parentChain.first.map { "Started by \($0)" } ?? "Child process"
        case .orphaned: return "Orphaned"
        case .launchdService: return "launchd service"
        case .system: return "Part of macOS"
        case .unknown: return "Unknown"
        }
    }

    static func locationText(_ location: LuskoProcessOrigin.Location) -> String? {
        switch location {
        case .yours: return "Yours (~/Library)"
        case .allUsers: return "All users (/Library)"
        case .apple: return "Apple (/System/Library)"
        case .none: return nil
        }
    }

    /// One sentence for the inspector and the dump.
    static func originSummary(_ origin: LuskoProcessOrigin) -> String {
        var text: String
        switch origin.kind {
        case .app:
            text = "Opened as an app (Dock, Finder, Spotlight, or reopened at login)"
        case .launchAgent:
            text = "Started by a LaunchAgent" + (origin.label.map { ": \($0)" } ?? "")
        case .launchDaemon:
            text = "Started by a LaunchDaemon" + (origin.label.map { ": \($0)" } ?? "")
        case .registeredByApp:
            text = "Background item registered by " + (origin.appName ?? "an app")
        case .systemExtension:
            text = "System extension approved in Login Items & Extensions"
        case .child:
            text = "Started by " + origin.parentChain.joined(separator: " ← ")
        case .orphaned:
            text = "Orphaned: the process that started it has exited, and nothing will start it again"
        case .launchdService:
            text = "Started by launchd on demand, as a helper of an app or of macOS"
        case .system:
            text = "Part of macOS: programs that ship with the system"
        case .unknown:
            text = "Unknown"
        }
        if origin.startsAtLogin { text += ". Starts at login" }
        if origin.restartsIfQuit { text += ". Restarts if quit" }
        return text
    }

    static func ruleExplanation(_ rule: LuskoGroupRule) -> String {
        switch rule {
        case .responsibleApp: return "macOS says this app is responsible for these processes."
        case .insideAppBundle: return "Their programs are inside this app."
        case .jobTiedToApp: return "Their launchd job belongs to this app."
        case .vendor: return "Their programs are signed by the same company."
        case .jobLabel: return "Grouped by their launchd job, since the program itself is not specific."
        case .macOS: return "Programs that ship with macOS."
        case .ancestor: return "Started by a process in this group."
        case .standalone: return "Grouped by the program they run."
        }
    }

    // MARK: Inspector

    static let inspectorTitle = "Details"
    static let inspectorEmpty = "Select a row to see where it starts from."
    static let fieldPath = "Program"
    static let fieldBundle = "App"
    static let fieldSigner = "Signed by"
    static let fieldGrouping = "Grouped because"
    static let fieldOrigin = "Starts from"
    static let fieldParents = "Started by"
    static let fieldLabel = "launchd label"
    static let fieldPlist = "Job file"
    static let fieldLocation = "Job location"
    static let fieldCommand = "Command line"
    static let fieldPid = "Process ID"
    static let fieldMemory = "Memory"
    static let fieldMembers = "Processes"
    static let startsAtLogin = "Starts at login"
    static let restartsIfQuit = "Restarts if quit"
    static let revealInFinder = "Reveal in Finder"
    static let copyPath = "Copy path"
    static let revealJob = "Reveal job file"
    static let closeInspector = "Close"
    static let showInspector = "Details"

    // MARK: Actions

    static let quit = "Quit"
    static let forceKill = "Force kill"
    static let systemGroupHelp = "macOS itself can’t be force-killed as a group. Pick a single process inside it."
    static let forceKillGroup = "Force kill group…"
    static let forceKillProcess = "Force kill…"
    static let protectedHelp = "This process keeps macOS or Lusko running and cannot be stopped from here."
    static let cancel = "Cancel"
    static func confirmTitle(_ name: String, count: Int) -> String {
        count == 1 ? "Force kill \(name)?" : "Force kill \(name) and its \(count) processes?"
    }
    static func confirmBody(count: Int, memory: String) -> String {
        "This ends \(count == 1 ? "1 process" : "\(count) processes") holding \(memory) at once, with no chance to save. Unsaved work in them is lost."
    }
    static let restartWarning = "This is a launchd job that restarts if it quits, so launchd will start it again."
    static let adminWarning = "Some of these processes belong to other users. macOS will ask for your administrator password."
    static func killResult(stopped: Int, skippedStale: Int, skippedProtected: Int) -> String {
        var text = stopped == 1 ? "Stopped 1 process" : "Stopped \(stopped) processes"
        if skippedStale > 0 { text += "; \(skippedStale) had already changed and were left alone" }
        if skippedProtected > 0 { text += "; \(skippedProtected) protected" }
        return text
    }

    // MARK: Launch items

    static let launchItemsTitle = "Installed launch items"
    static let launchItemsSubtitle = "Everything set to start on its own from your LaunchAgents and LaunchDaemons folders, running or not. You can turn off or remove the ones in your own LaunchAgents folder; the others are read-only."
    static let disableItem = "Disable"
    static let enableItem = "Enable"
    static let removeItem = "Remove"
    static let disabledTag = "Disabled"
    static func confirmTitle(_ action: LuskoLaunchItemAction, label: String) -> String {
        switch action {
        case .disable: return "Disable \(label)?"
        case .enable: return "Enable \(label)?"
        case .remove: return "Remove \(label)?"
        }
    }
    static func confirmBody(_ action: LuskoLaunchItemAction, path: String) -> String {
        switch action {
        case .disable: return "It is stopped now and will not start again at login. Enable brings it back. The file stays where it is.\n\n\(path)"
        case .enable: return "It is allowed to start again and is started now.\n\n\(path)"
        case .remove: return "It is stopped, then its file is moved to the Trash. You can put it back from the Trash.\n\n\(path)"
        }
    }
    static func refusalText(_ refusal: LuskoLaunchItemRefusal) -> String {
        switch refusal {
        case .systemProtected: return "Part of macOS: protected, nothing can be changed here."
        case .needsAdministrator: return "Installed for all users: needs an administrator, so it is read-only here."
        case .outsideLaunchFolders: return "Not a plain file in your LaunchAgents folder, so it is left alone."
        case .appleJob: return "An Apple job: left alone."
        case .badLabel: return "Its label is not safe to pass to launchctl, so it is left alone."
        }
    }
    static let launchItemsLimit = "Login items registered by apps (System Settings > General > Login Items & Extensions) cannot be read without administrator rights, so they are not listed here."
    static let launchItemsEmpty = "No launch items found."
    static let notRunning = "Not running"
    static let running = "Running"
    static let programMissing = "Program missing"
    static let programMissingHelp = "The program this item runs no longer exists. The app was probably removed and left this behind."
    static let ownerUnknown = "Owner unknown"
    static func owner(_ name: String) -> String { "From \(name)" }
    static let scopeYours = "Your LaunchAgents"
    static let scopeAllAgents = "All users' LaunchAgents"
    static let scopeAllDaemons = "LaunchDaemons"
    static let showOnlyNotRunning = "Not running only"
    static let tabProcesses = "Processes"
    static let tabLaunchItems = "Launch items"

    // MARK: Panel and settings

    static let panelTopApps = "Using the most memory"
    static let panelNoData = "Open Processes to read memory."
    static let settingsRefresh = "Refresh every"
    static func seconds(_ n: Int) -> String { n == 1 ? "1 second" : "\(n) seconds" }
    static let settingsRefreshDetail = "How often the open window re-reads processes. Nothing is read while the window is closed."
    static let settingsExpandMacOS = "Show macOS processes expanded"
    static let settingsExpandMacOSDetail = "The macOS row lists the system's own processes. It starts collapsed."
    static let settingsOpen = "Open Processes"
}
