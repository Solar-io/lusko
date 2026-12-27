// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleaner's window, the services the app already had behind Schedule, Options and WhatsApp files. The preferences, the
// schedulers and the WhatsApp manager are the same ones the old pages use, so both show the same thing.

import AppKit
import Combine

@MainActor
final class LuskoCleanerLive {
    private weak var settings: LuskoCleanerSettings?
    private weak var whatsApp: LuskoCleanerWhatsApp?
    private var watching: Set<AnyCancellable> = []
    private let defaults = UserDefaults.standard
    private var manager: WhatsAppDownloadManager { .shared }
    private var organizer: WhatsAppDownloadOrganizer { .shared }

    func attach(settings: LuskoCleanerSettings, whatsApp: LuskoCleanerWhatsApp) {
        self.settings = settings
        self.whatsApp = whatsApp
        settings.live = .init(schedule: { [weak self] in self?.save($0) }, options: { [weak self] in self?.save($0) },
                              ask: { [weak self] in self?.ask($0) })
        whatsApp.live = .init(
            rules: { [weak self] in self?.save($0) }, filing: { [weak self] in self?.save($0) },
            startDaily: { [weak self] in self?.startDaily(includingExisting: $0) },
            scan: { [weak self] in self?.manager.scan() }, tick: { [weak self] in self?.manager.setInclude($0, for: $1) },
            keep: { [weak self] on, id in on ? self?.manager.exclude(id) : self?.manager.removeExclusion(id) },
            tickByRules: { [weak self] in self?.manager.selectRules() }, move: { [weak self] in self?.move($0) },
            reveal: { [weak self] in self?.manager.reveal($0) }, chooseFolder: { [weak self] in self?.chooseFolder() },
            fileNow: { [weak self] in self?.organizer.runNow() }, undoFiling: { [weak self] in self?.organizer.undoLastRun() })

        // Each of these tells about a change just before it is made, so what is shown is read on the next turn.
        let changes: [AnyPublisher<Void, Never>] = [
            CleanerScheduler.shared.objectWillChange.eraseToAnyPublisher(),
            WhatsAppDownloadScheduler.shared.objectWillChange.eraseToAnyPublisher(),
            manager.objectWillChange.eraseToAnyPublisher(), organizer.objectWillChange.eraseToAnyPublisher(),
            Permissions.shared.objectWillChange.eraseToAnyPublisher()]
        Publishers.MergeMany(changes).receive(on: DispatchQueue.main).sink { [weak self] in self?.show() }.store(in: &watching)
        show()
    }

    /// When the window opens and when the app comes back to the front.
    func refresh() {
        Permissions.shared.refresh()
        if WhatsAppDownloadSupport.isEnabled, manager.phase == .idle { manager.scan() }
        show()
    }

    // MARK: What the services say

    private func show() {
        let permissions = Permissions.shared
        settings?.show(
            schedule: .init(frequency: .sanitized(defaults.string(forKey: DefaultsKey.cleanerScheduleFrequency) ?? "off"),
                            hour: defaults.integer(forKey: DefaultsKey.cleanerScheduleHour),
                            minute: defaults.integer(forKey: DefaultsKey.cleanerScheduleMinute),
                            weekday: defaults.integer(forKey: DefaultsKey.cleanerScheduleWeekday),
                            notify: defaults.bool(forKey: DefaultsKey.cleanerScheduleNotify),
                            next: CleanerScheduler.shared.nextFire, lastRun: date(DefaultsKey.cleanerLastAutoRun),
                            lastFreed: Int64(defaults.integer(forKey: DefaultsKey.cleanerLastAutoFreed)),
                            lastFailed: defaults.integer(forKey: DefaultsKey.cleanerLastAutoFailed)),
            options: .init(looksInFiles: defaults.bool(forKey: DefaultsKey.cleanerLooksInFiles),
                           screenshotDays: CleanerPolicy.sanitizedScreenshotAgeDays(
                               defaults.integer(forKey: DefaultsKey.cleanerScreenshotAgeDays)),
                           offersTrashedApps: defaults.bool(forKey: DefaultsKey.uninstallerWatchesTrash),
                           inCommandBar: defaults.bool(forKey: DefaultsKey.uninstallerCommandBarEnabled)),
            // Only a clear no is shown as missing: macOS says nothing about folders until something reads them.
            access: .init(fullDisk: permissions.fullDiskAccess, folders: manager.accessStatus != .denied,
                          notifications: permissions.notifications != .denied))

        let phase: LuskoCleanerWhatsApp.Phase
        var moved: LuskoCleanerWhatsApp.Moved?
        switch manager.phase {
        case .idle, .scanning: phase = .looking
        case .cleaning: phase = .moving
        case .results: phase = .ready
        case .failed: phase = .denied
        case let .done(count, bytes, failed):
            phase = .ready
            moved = .init(count: count, bytes: bytes, failed: failed)
        }
        whatsApp?.show(phase: phase, files: manager.candidates.map {
            .init(id: $0.id, name: $0.name, kind: $0.category, date: $0.downloadedAt, bytes: $0.size,
                  matches: $0.eligibleForRules, ticked: $0.include, kept: $0.excluded)
        }, moved: moved)
        let lastFiled = date(DefaultsKey.whatsAppOrganizerLastRun)
        whatsApp?.show(
            rules: .init(on: WhatsAppDownloadSupport.isEnabled,
                         kinds: WhatsAppDownloadSupport.decodedCategories(
                             defaults.string(forKey: DefaultsKey.whatsAppDownloadsCategories)),
                         keepDays: WhatsAppDownloadSupport.sanitizedRetentionDays(
                             defaults.integer(forKey: DefaultsKey.whatsAppDownloadsRetentionDays)),
                         daily: WhatsAppDownloadSupport.isEnabled && defaults.bool(forKey: DefaultsKey.whatsAppDownloadsAutomaticEnabled),
                         notify: defaults.bool(forKey: DefaultsKey.whatsAppDownloadsNotify)),
            filing: .init(on: defaults.bool(forKey: DefaultsKey.whatsAppOrganizerEnabled),
                          folder: LuskoCleanerFinder.short(WhatsAppDownloadOrganizer.destinationURL()?.path ?? "~/Downloads/WhatsApp"),
                          layout: WhatsAppOrganizerLayout(
                              rawValue: defaults.string(forKey: DefaultsKey.whatsAppOrganizerLayout) ?? "") ?? .flat,
                          delay: WhatsAppDownloadSupport.sanitizedOrganizerDelayMinutes(
                              defaults.integer(forKey: DefaultsKey.whatsAppOrganizerDelayMinutes)),
                          repeated: WhatsAppDuplicateAction(
                              rawValue: defaults.string(forKey: DefaultsKey.whatsAppOrganizerDuplicateAction) ?? "") ?? .trashNew,
                          kinds: WhatsAppDownloadSupport.decodedCategories(
                              defaults.string(forKey: DefaultsKey.whatsAppOrganizerCategories)),
                          busy: organizer.isBusy, canUndo: organizer.canUndo,
                          last: lastFiled.map {
                              .init(date: $0, moved: defaults.integer(forKey: DefaultsKey.whatsAppOrganizerLastMoved),
                                    repeats: defaults.integer(forKey: DefaultsKey.whatsAppOrganizerLastDuplicates))
                          }),
            nextCheck: WhatsAppDownloadScheduler.shared.nextFire)
    }

    private func date(_ key: String) -> Date? {
        let stamp = defaults.double(forKey: key)
        return stamp > 0 ? Date(timeIntervalSince1970: stamp) : nil
    }

    // MARK: Changes

    private func save(_ schedule: LuskoCleanerSettings.Schedule) {
        let asks = schedule.notify && !defaults.bool(forKey: DefaultsKey.cleanerScheduleNotify)
        defaults.set(schedule.frequency.rawValue, forKey: DefaultsKey.cleanerScheduleFrequency)
        defaults.set(schedule.hour, forKey: DefaultsKey.cleanerScheduleHour)
        defaults.set(schedule.minute, forKey: DefaultsKey.cleanerScheduleMinute)
        defaults.set(schedule.weekday, forKey: DefaultsKey.cleanerScheduleWeekday)
        defaults.set(schedule.notify, forKey: DefaultsKey.cleanerScheduleNotify)
        if asks { Notifier.requestPermission() }
        CleanerScheduler.shared.syncWithPreferences()
    }

    private func save(_ options: LuskoCleanerSettings.Options) {
        defaults.set(options.looksInFiles, forKey: DefaultsKey.cleanerLooksInFiles)
        defaults.set(options.screenshotDays, forKey: DefaultsKey.cleanerScreenshotAgeDays)
        defaults.set(options.offersTrashedApps, forKey: DefaultsKey.uninstallerWatchesTrash)
        defaults.set(options.inCommandBar, forKey: DefaultsKey.uninstallerCommandBarEnabled)
        TrashAppWatcher.shared.syncWithPreferences()
    }

    private func ask(_ access: LuskoCleanerSettings.Ask) {
        switch access {
        case .fullDisk: Permissions.shared.requestFullDiskAccess()
        case .folders: Permissions.shared.openFilesAndFoldersSettings()
        case .notifications: Permissions.shared.openNotificationSettings()
        }
    }

    private func save(_ rules: LuskoCleanerWhatsApp.Rules) {
        let asks = rules.notify && !defaults.bool(forKey: DefaultsKey.whatsAppDownloadsNotify)
        let rescans = rules.keepDays != defaults.integer(forKey: DefaultsKey.whatsAppDownloadsRetentionDays)
            || rules.kinds != WhatsAppDownloadSupport.decodedCategories(defaults.string(forKey: DefaultsKey.whatsAppDownloadsCategories))
        defaults.set(rules.on, forKey: DefaultsKey.whatsAppDownloadsEnabled)
        defaults.set(rules.daily, forKey: DefaultsKey.whatsAppDownloadsAutomaticEnabled)
        defaults.set(WhatsAppDownloadSupport.encodedCategories(rules.kinds), forKey: DefaultsKey.whatsAppDownloadsCategories)
        defaults.set(rules.keepDays, forKey: DefaultsKey.whatsAppDownloadsRetentionDays)
        defaults.set(rules.notify, forKey: DefaultsKey.whatsAppDownloadsNotify)
        if asks { Notifier.requestPermission() }
        WhatsAppDownloadScheduler.shared.syncWithPreferences()
        organizer.syncWithPreferences()
        // The rules are applied while scanning.
        if rules.on, rescans { manager.scan() }
    }

    private func startDaily(includingExisting: Bool) {
        defaults.set(includingExisting, forKey: DefaultsKey.whatsAppDownloadsIncludeExisting)
        defaults.set(Date().timeIntervalSince1970, forKey: DefaultsKey.whatsAppDownloadsAutomaticStartDate)
        defaults.set(true, forKey: DefaultsKey.whatsAppDownloadsAutomaticEnabled)
        if defaults.bool(forKey: DefaultsKey.whatsAppDownloadsNotify) { Notifier.requestPermission() }
        WhatsAppDownloadScheduler.shared.syncWithPreferences()
        manager.scan()
    }

    /// The manager moves what is ticked, so exactly the reviewed files are ticked first.
    private func move(_ ids: Set<String>) {
        for file in manager.candidates { manager.setInclude(ids.contains(file.id), for: file.id) }
        manager.cleanSelected(automatic: false)
    }

    private func save(_ filing: LuskoCleanerWhatsApp.Filing) {
        defaults.set(filing.on, forKey: DefaultsKey.whatsAppOrganizerEnabled)
        defaults.set(filing.layout.rawValue, forKey: DefaultsKey.whatsAppOrganizerLayout)
        defaults.set(filing.delay, forKey: DefaultsKey.whatsAppOrganizerDelayMinutes)
        defaults.set(filing.repeated.rawValue, forKey: DefaultsKey.whatsAppOrganizerDuplicateAction)
        defaults.set(WhatsAppDownloadSupport.encodedCategories(filing.kinds), forKey: DefaultsKey.whatsAppOrganizerCategories)
        organizer.syncWithPreferences()
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = WhatsAppDownloadOrganizer.destinationURL()
        guard panel.runModal() == .OK, !organizer.setDestination(panel.url) else { return show() }
        // Downloads itself cannot be the folder.
        let alert = NSAlert()
        alert.messageText = WhatsAppOrganizerStrings.localized(LuskoLocale.language).invalidDestination
        alert.runModal()
    }
}
