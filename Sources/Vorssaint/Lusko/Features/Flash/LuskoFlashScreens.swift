// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I I7.7 (docs/plans/LUSKO_FLASH_BACKUP_DESIGN.md §6). The page-level decisions the screens draw, as pure
// functions so each one is pinned by a named test: which mode is on screen and when the switcher locks, what a
// mode change does to the shared Write/Restore flow, the step titles and button words per flow, how a drive row
// reads in a multi-drive selection, and the URL form. Foundation only (the views in Surface/ only draw these).

import Foundation

// MARK: - Everything the page draws

/// One value per screen state, so the fixture renderer and the live page draw from the same thing.
struct FlashScreen: Equatable {
    var mode: FlashPageMode = .write
    var flash = FlashFlowState()
    var backup = BackupFlowState()
    var disks = FlashDisksState()
    var tool = FlashImageToolState()
    var url = FlashURLDraft()
    /// Free space at the backup destination, for the preflight line (nil: not known).
    var backupFree: UInt64?

    var locked: Bool { FlashModeSwitch.isLocked(flash: flash, backupRunning: backup.isRunning, toolRunning: tool.running) }
}

// MARK: - Mode switcher

/// The four parts of the Flash page. Plain, literal names (Write image, Back up, Restore, Disks).
enum FlashPageMode: String, CaseIterable, Equatable, Identifiable {
    case write, backup, restore, disks

    var id: String { rawValue }

    var title: String {
        switch self {
        case .write: return LuskoToolWords.text("Write image")
        case .backup: return LuskoToolWords.text("Back up")
        case .restore: return LuskoToolWords.text("Restore")
        case .disks: return LuskoToolWords.text("Disks")
        }
    }
}

enum FlashModeSwitch {
    /// The switcher is locked while ANY job runs (a write, restore or clone; a backup; an image tool), so the screen
    /// that owns the running job cannot be navigated away from and a second job cannot be started beside it.
    static func isLocked(flash: FlashFlowState, backupRunning: Bool, toolRunning: Bool) -> Bool {
        flash.step == .progress || backupRunning || toolRunning
    }

    enum Effect: Equatable {
        case keep
        /// Clear the shared Write/Restore flow (the coordinator's `clearImage`).
        case resetFlow
    }

    /// Write image and Restore share one coordinator. Entering Restore with a write in place (or Write image with a
    /// restore in place) clears it, so a flash image is never shown under "Restore" nor a backup under "Write
    /// image". Back up and Disks have their own state and leave the shared flow alone.
    static func effect(to mode: FlashPageMode, flash: FlashFlowState) -> Effect {
        switch mode {
        case .restore: return (flash.kind == .restore || isIdle(flash)) ? .keep : .resetFlow
        case .write: return flash.kind == .restore ? .resetFlow : .keep
        case .backup, .disks: return .keep
        }
    }

    /// Nothing chosen yet: the very first screen of Write image.
    static func isIdle(_ flash: FlashFlowState) -> Bool {
        flash.kind == .flash && flash.step == .image && flash.imageStatus == .none && flash.image == nil
    }

    /// The mode that owns a running or finished shared flow (a restore belongs under Restore, a flash or a clone
    /// under Write image). Used when the page opens on a flow already underway.
    static func mode(for flash: FlashFlowState, current: FlashPageMode) -> FlashPageMode {
        switch flash.kind {
        case .restore: return .restore
        case .flash, .clone: return current == .restore && !isIdle(flash) ? .write : current
        }
    }
}

// MARK: - Copy that depends on the flow

enum FlashScreenCopy {
    /// The four step titles at the top of a flow.
    static func stepTitles(mode: FlashPageMode, kind: FlashFlowKind) -> [String] {
        if mode == .restore || kind == .restore { return [LuskoToolWords.text("Backup"), LuskoToolWords.text("Drive"), LuskoToolWords.text("Confirm"), LuskoToolWords.text("Restore")] }
        if kind == .clone { return [LuskoToolWords.text("Source"), LuskoToolWords.text("Drives"), LuskoToolWords.text("Confirm"), LuskoToolWords.text("Copy")] }
        return FlashStepIndicator.titles
    }

    static var backupStepTitles: [String] {
        [LuskoToolWords.text("Drive"), LuskoToolWords.text("Save as"), LuskoToolWords.text("Confirm"), LuskoToolWords.text("Back up")]
    }

    /// The button that leaves the drive step.
    static func startButton(kind: FlashFlowKind) -> String {
        switch kind {
        case .flash: return LuskoFlashStrings.flashButton
        case .restore: return LuskoToolWords.text("Restore…")
        case .clone: return LuskoToolWords.text("Copy…")
        }
    }

    /// The button on the result screen.
    static func resultButton(kind: FlashFlowKind, success: Bool) -> String {
        guard success else { return LuskoFlashStrings.startOver }
        switch kind {
        case .flash: return LuskoFlashStrings.flashAnother
        case .restore: return LuskoToolWords.text("Restore another")
        case .clone: return LuskoToolWords.text("Copy another")
        }
    }

    /// The confirm sheet's title: one drive, or the number of drives.
    static func confirmTitle(count: Int) -> String {
        count > 1 ? String(format: LuskoToolWords.text("Erase %d drives?"), count) : LuskoFlashStrings.confirmTitle
    }

    /// The confirm sheet's sentence, naming what replaces the drives' contents.
    static func confirmBody(kind: FlashFlowKind, image: String, source: String?, drives: [String]) -> String {
        let target = drives.count == 1 ? drives[0] : String(format: LuskoToolWords.text("these %d drives"), drives.count)
        switch kind {
        case .clone:
            let copied = source ?? LuskoToolWords.text("the source drive")
            return String(format: LuskoToolWords.text("Everything on %@ will be erased and replaced with a copy of %@. This cannot be undone."), target, copied)
        case .restore:
            return String(format: LuskoToolWords.text("Everything on %@ will be erased and replaced with the backup %@. This cannot be undone."), target, image)
        case .flash:
            return String(format: LuskoToolWords.text("Everything on %@ will be erased and replaced with %@. This cannot be undone."), target, image)
        }
    }

    /// What to type for the selection, and the sentence that asks for it (nil when no typing is needed).
    static func typedPrompt(rows: [FlashDriveRow]) -> (expected: String, prompt: String)? {
        if rows.count > 1 {
            let phrase = LuskoFlashStrings.multiPhrase(count: rows.count)
            return (phrase, LuskoFlashStrings.typePrompt(name: phrase))
        }
        guard let row = rows.first, row.requiresTypedConfirmation else { return nil }
        let name = FlashConfirmation.expectedText(for: row)
        return (name, LuskoFlashStrings.typePrompt(name: name))
    }

    /// The result title in the words of the flow: the outcome table says "Flash complete"; a restore says
    /// "Restore complete" and a clone "Copy complete". Failures keep their own titles' meaning, with the same swap.
    static func resultTitle(kind: FlashFlowKind, outcome: FlashOutcome?) -> String {
        guard let title = outcome?.title else { return "" }
        let noun: String
        switch kind {
        case .flash: return title
        case .restore: noun = LuskoToolWords.text("Restore")
        case .clone: noun = LuskoToolWords.text("Copy")
        }
        // The outcome table opens with the flow's own word: "Flash" in English, "Flashen" in German.
        let lead = LuskoLocale.language == .de ? "Flashen" : "Flash"
        return title.hasPrefix(lead) ? noun + title.dropFirst(lead.count) : title
    }

    /// The sentence under the result title. A validated restore that also grew its partition says so.
    static func resultDetail(kind: FlashFlowKind, outcome: FlashOutcome?, expanded: Bool) -> String {
        guard let outcome else { return "" }
        if kind == .restore, expanded, outcome.kind == .success, outcome.verified, outcome.devices.isEmpty {
            return LuskoToolWords.text("The backup was written and validated, and its Linux partition now fills the drive. The drive was ejected; you can unplug it now.")
        }
        return outcome.detail
    }

    /// Under a disabled Cancel button while the partition is being resized.
    static var cancelLockedDuringResize: String {
        LuskoToolWords.text("Cancel is not available while the filesystem is resized: stopping it half way would damage the drive. It takes a minute or two.")
    }

    static var chooseDrives: String { LuskoToolWords.text("Choose drives") }
    static var chooseDrivesHint: String { LuskoToolWords.text("Choose one or more, up to 8. Each one is erased.") }
    static func chosenCount(_ n: Int) -> String {
        n == 1 ? LuskoToolWords.text("1 chosen") : String(format: LuskoToolWords.text("%d chosen"), n)
    }
}

// MARK: - Drive rows in a multi-drive selection

enum FlashDriveMark: Equatable {
    case chosen
    case open
    case blocked
}

enum FlashDriveSelection {
    static func mark(_ row: FlashDriveRow, selected: [String]) -> FlashDriveMark {
        if !row.isSelectable { return .blocked }
        return selected.contains(row.id) ? .chosen : .open
    }
}

// MARK: - URL source form

/// What the owner has typed into "Flash from a URL". The password lives here only until the download starts.
struct FlashURLDraft: Equatable {
    var open = false
    var address = ""
    var username = ""
    var password = ""

    var trimmedAddress: String { address.trimmingCharacters(in: .whitespacesAndNewlines) }
    var canDownload: Bool { !trimmedAddress.isEmpty }
    /// nil when the field is blank, so the coordinator never sees an empty credential.
    var usernameOrNil: String? { username.isEmpty ? nil : username }
    var passwordOrNil: String? { password.isEmpty ? nil : password }

    static func hint(allowHTTP: Bool) -> String {
        allowHTTP
            ? LuskoToolWords.text("Plain http:// is allowed in Options, but never with a username or password. The image is downloaded first, then checked like a file.")
            : LuskoToolWords.text("Only https:// addresses. The image is downloaded first, then checked like a file. A username and password are used for this download only and are never saved.")
    }
}

// MARK: - Download progress (URL source)

enum FlashDownloadCopy {
    static func line(received: UInt64, total: UInt64?) -> String {
        if let total, total > 0 { return String(format: LuskoToolWords.text("%@ of %@"), "\(FlashFormat.bytes(received))", "\(FlashFormat.bytes(total))") }
        return "\(FlashFormat.bytes(received)) downloaded"
    }

    static func fraction(received: UInt64, total: UInt64?) -> Double? {
        guard let total, total > 0 else { return nil }
        return min(1, Double(received) / Double(total))
    }
}

// MARK: - Restore summary

enum FlashRestoreCopy {
    /// "From SanDisk Ultra · 31.9 GB drive · 16 Oct 2026", from the backup's `.lusko.json`.
    static func provenance(_ meta: BackupMeta?) -> String? {
        guard let meta else { return nil }
        var parts: [String] = []
        // `sourceModel` is the drive's label ("SanDisk Extreme, 63.9 GB"), which already carries its size.
        if !meta.sourceModel.isEmpty { parts.append(String(format: LuskoToolWords.text("From %@"), meta.sourceModel)) }
        else if meta.sourceMediaBytes > 0 { parts.append(String(format: LuskoToolWords.text("From a %@ drive"), FlashFormat.bytes(meta.sourceMediaBytes))) }
        if let date = ISO8601DateFormatter().date(from: meta.created) {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_GB")
            f.dateFormat = "d MMM yyyy"
            f.timeZone = TimeZone(identifier: "UTC")
            parts.append(f.string(from: date))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// The outline tags on a backup: the checksum verdict, and whether it was shrunk.
    static func tags(_ info: FlashRestoreInfo?) -> [(text: String, tone: FlashTagTone)] {
        guard let info else { return [] }
        var out: [(String, FlashTagTone)] = []
        switch info.checksum {
        case .verified: out.append((LuskoToolWords.text("Checksum OK"), .positive))
        case .absent: out.append((LuskoToolWords.text("No checksum file"), .caution))
        }
        if info.meta?.shrunk == true { out.append((LuskoToolWords.text("Shrunk"), .neutral)) }
        return out
    }
}

enum FlashTagTone: Equatable { case positive, caution, critical, neutral, accent }

// MARK: - Log lines for the Write image / Restore flow

/// The app's own steps, for the Flash log: what changed between two states of the shared flow. Every line still goes
/// through `FlashLogStore.append`, which redacts it before it is kept.
enum FlashLogEvents {
    static func lines(from old: FlashFlowState, to new: FlashFlowState) -> [String] {
        let noun: String
        switch new.kind {
        case .flash: noun = "Flash"
        case .restore: noun = LuskoToolWords.text("Restore")
        case .clone: noun = LuskoToolWords.text("Clone")
        }
        var out: [String] = []
        if old.image == nil, let image = new.image {
            out.append(String(format: LuskoToolWords.text(new.kind == .restore ? "%@: backup ready, %@, %@, SHA-256 %@" : "%@: image ready, %@, %@, SHA-256 %@"),
                              noun, image.name, FlashFormat.bytes(image.bytes), String(image.sha256.prefix(16))))
        }
        if case .failed(let why) = new.imageStatus, old.imageStatus != new.imageStatus {
            out.append(String(format: LuskoToolWords.text("%@: not usable: %@"), noun, why))
        }
        if old.cloneSource == nil, let source = new.cloneSource {
            out.append(String(format: LuskoToolWords.text("Clone: copying %@ (%@)"), source.label, source.facts.bsdName))
        }
        if old.step != .progress, new.step == .progress {
            let drives = new.selectedRows.map { "\($0.label) (\($0.facts.bsdName))" }.joined(separator: ", ")
            out.append(String(format: LuskoToolWords.text("%@: started on %@%@%@"), noun, drives,
                              new.verify ? "" : LuskoToolWords.text(", without validation"),
                              new.expandOn ? LuskoToolWords.text(", growing the partition") : ""))
        }
        if new.step == .progress, let status = new.tracker?.statusText, status != old.tracker?.statusText {
            out.append("\(noun): \(status)")
        }
        if old.outcome == nil, let outcome = new.outcome {
            out.append("\(noun): \(outcome.title). \(outcome.detail)")
            for device in outcome.devices { out.append("\(noun): \(device.label) (\(device.dev)): \(device.detail)") }
        }
        return out
    }
}

// MARK: - Options shown on each page

/// Which settings rows a page shows: only the ones that change what that page does, and none while a job runs or
/// its result is on screen (the result is what matters then).
enum FlashOptionRow: Hashable { case decompressFirst, notifications, allowHTTP, trim, extraFree, keepRaw }

enum FlashOptionRows {
    static func rows(mode: FlashPageMode, kind: FlashFlowKind = .flash) -> [FlashOptionRow] {
        switch mode {
        // A clone reads a drive: nothing is decompressed or downloaded.
        case .write where kind == .clone: return [.notifications]
        case .write: return [.decompressFirst, .allowHTTP, .notifications, .trim]
        case .restore: return [.decompressFirst, .notifications]
        case .backup: return [.extraFree, .keepRaw, .notifications]
        case .disks: return []
        }
    }

    /// The Settings page lists every option once, whatever the Flash window is doing.
    static let settingsRows: [FlashOptionRow] = [.decompressFirst, .allowHTTP, .notifications, .extraFree, .keepRaw, .trim]

    static func visible(mode: FlashPageMode, flash: FlashFlowState, backup: BackupFlowState) -> Bool {
        switch mode {
        case .write, .restore: return flash.step != .progress && flash.step != .result
        case .backup: return backup.step != .progress && backup.step != .result
        case .disks: return false
        }
    }
}

// MARK: - The Flash window (app windows, docs/design/apps)

/// What the Flash window's three slots and its progress screen say, decided here so every line is pinned by a
/// test. `Surface/LuskoFlashWindowViews.swift` only draws these. Nothing here starts, changes or stops a job.
enum FlashWindowCopy {
    /// The small badge on the image's tile: the file's extension ("ISO", "IMG", "XZ"), or "IMG".
    static func badge(name: String) -> String {
        let ext = (name as NSString).pathExtension.uppercased()
        return (1...4).contains(ext.count) && ext.allSatisfy({ $0.isLetter || $0.isNumber }) ? ext : "IMG"
    }

    /// "from Downloads" for a file, the host for a downloaded image.
    static func origin(_ image: FlashImageSummary) -> String? {
        switch image.origin {
        case .url(let address):
            return URLComponents(string: address)?.host.map { String(format: LuskoToolWords.text("from %@"), "\($0)") }
        case .file:
            let folder = ((image.path as NSString).deletingLastPathComponent as NSString).lastPathComponent
            return folder.isEmpty || folder == "/" ? nil : String(format: LuskoToolWords.text("from %@"), "\(folder)")
        }
    }

    /// What the image's first bytes showed, as outline tags. Only what was read; nothing is claimed beyond it.
    static func traitTags(_ traits: FlashImageTraits) -> [String] {
        var tags: [String] = []
        if traits.isISO9660 { tags.append("ISO 9660") }
        if traits.hasGPTHeader { tags.append("GPT") } else if traits.hasMBRSignature { tags.append("MBR") }
        return tags
    }

    /// What is on a drive today, from its mounted volumes: the sentence under "Will be erased".
    static func holds(_ volumes: [FlashMountedVolume]) -> String {
        let names = volumes.map(\.name).filter { !$0.isEmpty }
        switch names.count {
        case 0: return LuskoToolWords.text("Nothing on it is mounted. Everything on it is erased.")
        case 1: return String(format: LuskoToolWords.text("Holds %@ today."), names[0])
        case 2: return String(format: LuskoToolWords.text("Holds %@ and %@ today."), names[0], names[1])
        default: return String(format: LuskoToolWords.text("Holds %@ and %d other volumes today."), names[0], names.count - 1)
        }
    }

    /// The Write slot's big two lines: "2.8 GB onto" / "SanDisk Ultra" (or "3 drives").
    static func writeHeadline(kind: FlashFlowKind, bytes: UInt64, drives: [FlashDriveRow]) -> (String, String)? {
        guard !drives.isEmpty else { return nil }
        let target = drives.count == 1 ? drives[0].name : String(format: LuskoToolWords.text("%d drives"), drives.count)
        switch kind {
        case .clone: return (String(format: LuskoToolWords.text("Copy %@ onto"), FlashFormat.bytes(bytes)), target)
        case .restore: return (String(format: LuskoToolWords.text("Restore %@ onto"), FlashFormat.bytes(bytes)), target)
        case .flash: return (String(format: LuskoToolWords.text("%@ onto"), FlashFormat.bytes(bytes)), target)
        }
    }

    /// The last step of the route strip and what it means.
    static func finishStep(verify: Bool, expand: Bool) -> (title: String, detail: String) {
        if verify && expand { return (LuskoToolWords.text("Validate, grow, eject"), LuskoToolWords.text("Reads every block back, then grows the partition")) }
        if verify { return (LuskoToolWords.text("Validate, then eject"), LuskoToolWords.text("Reads every block back")) }
        return (LuskoToolWords.text("Eject when done"), LuskoToolWords.text("Not read back"))
    }

    /// The big number: whole percent, never 100 until the phase has really finished.
    static func percent(_ fraction: Double) -> Int {
        let value = Int((fraction * 100).rounded(.down))
        return min(fraction >= 1 ? 100 : 99, max(0, value))
    }

    /// The line under the number: ("Writing", "3.8 of 6.1 GB to SanDisk Ultra").
    static func heroLine(_ tracker: FlashProgressTracker, target: String) -> (verb: String, rest: String) {
        let amount: String = {
            guard tracker.total > 0 else { return "" }
            let done = FlashFormat.bytes(tracker.done), total = FlashFormat.bytes(tracker.total)
            // "3.8 GB of 6.1 GB" reads as "3.8 of 6.1 GB" when the units match.
            let doneParts = done.split(separator: " "), totalParts = total.split(separator: " ")
            let left = doneParts.last == totalParts.last ? String(doneParts.first ?? "") : done
            return String(format: LuskoToolWords.text("%@ of %@ "), "\(left)", "\(total)")
        }()
        switch tracker.stage {
        case .flashing: return (LuskoToolWords.text("Writing"), String(format: LuskoToolWords.text("%@to %@"), "\(amount)", "\(target)"))
        case .verifying: return (LuskoToolWords.text("Validating"), String(format: LuskoToolWords.text("%@on %@"), "\(amount)", "\(target)"))
        case .expanding: return (tracker.statusText, String(format: LuskoToolWords.text("on %@"), "\(target)"))
        case .finishing, .finished: return (LuskoFlashStrings.phaseFinishing, target)
        case .authorising, .preparing: return (tracker.statusText, "")
        }
    }

    /// "about 4 min", "under a minute", "about 1 h 5 min". Nil when there is no honest estimate.
    static func timeLeft(seconds: Double?) -> String? {
        guard let seconds, seconds.isFinite, seconds >= 0, seconds < 100 * 3600 else { return nil }
        if seconds < 60 { return LuskoToolWords.text("under a minute") }
        let minutes = Int((seconds / 60).rounded())
        if minutes < 60 { return String(format: LuskoToolWords.text("about %@ min"), "\(minutes)") }
        let rest = minutes % 60
        return rest == 0 ? String(format: LuskoToolWords.text("about %@ h"), "\(minutes / 60)") : String(format: LuskoToolWords.text("about %@ h %@ min"), "\(minutes / 60)", "\(rest)")
    }

    /// The lanes under the number, one per byte-moving phase: write, then validate, then grow.
    static func lanes(_ tracker: FlashProgressTracker) -> [FlashLane] {
        let rows = tracker.phases.filter { $0.id == .flashing || $0.id == .verifying || $0.id == .expanding }
        return rows.map { row in
            let title: String = {
                switch row.id {
                case .verifying: return LuskoToolWords.text("Validate")
                case .expanding: return LuskoToolWords.text("Grow")
                default: return LuskoToolWords.text("Write")
                }
            }()
            let weight: Double = row.id == .flashing ? 6 : (row.id == .verifying ? 3 : 2)
            switch row.state {
            case .done:
                return FlashLane(id: row.id, title: title, fraction: 1, caption: LuskoToolWords.text("Done"), weight: weight, active: false)
            case .pending:
                let caption = row.id == .flashing ? LuskoToolWords.text("Not started yet")
                    : (row.id == .verifying ? LuskoToolWords.text("Waits for the write") : LuskoToolWords.text("Waits for the check"))
                return FlashLane(id: row.id, title: title, fraction: 0, caption: caption, weight: weight, active: false)
            case .active:
                let caption: String = {
                    if row.id == .expanding { return tracker.statusText }
                    guard tracker.total > 0 else { return LuskoToolWords.text("Starting") }
                    return "\(FlashFormat.bytes(tracker.done)) / \(FlashFormat.bytes(tracker.total))"
                }()
                return FlashLane(id: row.id, title: title, fraction: tracker.fraction ?? 0, caption: caption,
                                 weight: weight, active: true)
            }
        }
    }

    /// The third stat: what comes after the running phase, with a rough time when the write speed gives one.
    static func then(_ tracker: FlashProgressTracker) -> (title: String, detail: String?)? {
        let phases = tracker.phases
        guard let active = phases.firstIndex(where: { $0.state == .active }),
              let next = phases[(active + 1)...].first(where: { $0.state == .pending }) else { return nil }
        switch next.id {
        case .verifying:
            // Reading back is at least as fast as writing, so the write speed gives an upper bound.
            let estimate = tracker.bytesPerSecond.flatMap { $0 > 0 && tracker.total > 0 ? Double(tracker.total) / $0 : nil }
            return (LuskoToolWords.text("Validate"), estimate.flatMap(timeLeft(seconds:)).map { $0.replacingOccurrences(of: "about ", with: "~") })
        case .expanding: return (LuskoToolWords.text("Grow"), nil)
        case .finishing: return (LuskoToolWords.text("Eject"), nil)
        case .flashing, .decompressing: return nil
        }
    }

    /// The plain line beside Cancel: which drive must stay in.
    static func keepPluggedIn(_ drives: [String]) -> String {
        switch drives.count {
        case 0: return LuskoToolWords.text("Keep the drive plugged in. Flash tells you when it is safe to remove.")
        case 1: return String(format: LuskoToolWords.text("Keep %@ plugged in. Flash tells you when it is safe to remove."), drives[0])
        default: return String(format: LuskoToolWords.text("Keep all %d drives plugged in. Flash tells you when they are safe to remove."), drives.count)
        }
    }
}

/// One lane under the progress number. `weight` is its share of the row's width.
struct FlashLane: Equatable, Identifiable {
    var id: FlashPhaseID
    var title: String
    var fraction: Double
    var caption: String
    var weight: Double
    var active: Bool
}

/// The write speed over the last minute, one sample a second, for the chart under the number. The window keeps
/// it while it is open; closing the window drops it and nothing else (the write never reads it).
struct FlashSpeedHistory: Equatable {
    static let capacity = 60
    private(set) var samples: [Double] = []
    private var second: Int?

    /// Takes the tracker's speed while it writes. One sample per whole second: a second line in the same second
    /// replaces the first.
    mutating func record(_ tracker: FlashProgressTracker?, now: Double) {
        guard let tracker, tracker.stage == .flashing, let speed = tracker.bytesPerSecond, speed.isFinite, speed >= 0 else { return }
        let tick = Int(now.rounded(.down))
        if tick == second, !samples.isEmpty {
            samples[samples.count - 1] = speed
        } else {
            samples.append(speed)
            second = tick
        }
        if samples.count > Self.capacity { samples.removeFirst(samples.count - Self.capacity) }
    }

    /// The chart's top line: the fastest sample rounded up to 1, 2 or 5 times a power of ten (in MB/s), so the
    /// gridlines read as round numbers.
    var scaleTop: Double {
        let peak = (samples.max() ?? 0) / 1_000_000
        guard peak > 0 else { return 1_000_000 }
        let magnitude = pow(10, floor(log10(peak)))
        let step = [1.0, 2, 5, 10].first { $0 * magnitude >= peak } ?? 10
        return step * magnitude * 1_000_000
    }
}
