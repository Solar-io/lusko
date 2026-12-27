// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Flash window (Lusko app windows, docs/design/apps, "Flash"). APP-ONLY, PRESENTATIONAL.
//
// One job at a time, read left to right: the image, the drive and Write sit side by side as three numbered
// slots, so nothing hides behind a Next button. The drive slot says in red what will be erased and what is on the
// drive today. While a job runs the window becomes the progress screen: one big number, speed, time left, what
// comes next, the lanes for write and validate, the write speed over the last minute, and a plain line saying
// which drive to keep plugged in.
//
// SAFETY. Like the page it replaces, this view takes a `FlashScreen` and a bag of closures and holds nothing that
// a write depends on. Write still opens the same confirm sheet (`LuskoFlashConfirmSheet`), which still asks for
// the same confirmation; Cancel still calls the same action. The only state kept here is the speed chart's
// samples, which nothing reads but the chart: closing the window drops them and changes nothing else.
// The modes (Write image, Back up, Restore, Disks) move into the title bar; Back up and Disks keep their screens.

import SwiftUI

struct LuskoFlashWindowView: View {
    let screen: FlashScreen
    let options: FlashOptions
    var unavailable: String?
    var actions = LuskoFlashActions()
    var presentsConfirmSheet = true

    @State private var speeds: FlashSpeedHistory

    /// `seedSpeeds` fills the speed chart up front; only the fixture renderer passes one.
    init(screen: FlashScreen, options: FlashOptions, unavailable: String? = nil, actions: LuskoFlashActions = LuskoFlashActions(),
         presentsConfirmSheet: Bool = true, seedSpeeds: FlashSpeedHistory = FlashSpeedHistory()) {
        self.screen = screen
        self.options = options
        self.unavailable = unavailable
        self.actions = actions
        self.presentsConfirmSheet = presentsConfirmSheet
        _speeds = State(initialValue: seedSpeeds)
    }

    private var state: FlashFlowState { screen.flash }
    private var isRestore: Bool { screen.mode == .restore || state.kind == .restore }

    var body: some View {
        VStack(spacing: 0) {
            LuskoFlashTitleBar(mode: screen.mode, locked: screen.locked, showsModes: unavailable == nil, actions: actions)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(LuskoTheme.window)
        .ignoresSafeArea(.container, edges: .top)
        .onChange(of: state.tracker) { _, tracker in speeds.record(tracker, now: Date().timeIntervalSince1970) }
        .onChange(of: state.step) { old, new in
            if new == .progress, old != .progress { speeds = FlashSpeedHistory() }
        }
        .sheet(isPresented: Binding(
            get: { presentsConfirmSheet && unavailable == nil && (screen.mode == .write || screen.mode == .restore) && state.step == .confirm },
            set: { if !$0 { actions.back() } })) {
            LuskoFlashConfirmSheet(state: state, actions: actions)
        }
        .accessibilityIdentifier("flash.window.content")
    }

    @ViewBuilder private var content: some View {
        if let unavailable {
            unavailableView(unavailable)
        } else {
            switch screen.mode {
            case .write, .restore:
                switch state.step {
                case .progress:
                    LuskoFlashProgressScreen(state: state, speeds: speeds, actions: actions)
                case .result:
                    resultScreen
                case .image, .drive, .confirm:
                    slotsScreen
                }
            case .backup:
                Form {
                    LuskoFlashBackupSections(state: screen.backup, free: screen.backupFree, actions: actions.backup,
                                             presentsConfirmSheet: presentsConfirmSheet)
                }
                .formStyle(.mixer)
            case .disks:
                Form { LuskoFlashDisksSections(disks: screen.disks, tool: screen.tool, actions: actions.disks) }
                    .formStyle(.mixer)
            }
        }
    }

    private func unavailableView(_ text: String) -> some View {
        VStack {
            Spacer(minLength: 0)
            HStack(alignment: .top, spacing: 12) {
                FlashTile(symbol: "externaldrive.badge.xmark", tint: LuskoFlashPalette.caution)
                VStack(alignment: .leading, spacing: 10) {
                    Text(text).font(.system(size: 13)).foregroundStyle(LuskoTheme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    if let move = actions.moveToApplications {
                        Button(LuskoFlashStrings.moveToApplications, action: move)
                            .buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("flash.moveToApplications")
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(18)
            .frame(maxWidth: 520)
            .luskoCardBackground(radius: FlashWindowMetrics.radius)
            Spacer(minLength: 0)
        }
        .padding(24)
    }

    // MARK: Ready: three slots

    /// The three slots fill the window's height, so Write sits at the bottom of its slot whatever the size; a long
    /// drive list scrolls inside its own slot instead of pushing Write off the screen.
    @ViewBuilder private var slotsScreen: some View {
        if state.step == .image, screen.url.open, !isRestore, state.kind != .clone, !(isDownloading || isReading) {
            ScrollView {
                LuskoFlashURLForm(draft: screen.url, allowHTTP: options.allowUnencryptedDownloads, actions: actions)
                    .padding(18)
                    .luskoCardBackground(radius: FlashWindowMetrics.radius)
                    .padding(.horizontal, 24)
                    .padding(.top, 8)
                    .padding(.bottom, 22)
            }
            .scrollBounceBehavior(.basedOnSize)
        } else {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 8) {
                    imageSlot
                    FlashSlotArrow()
                    driveSlot
                    FlashSlotArrow()
                    writeSlot
                }
                .frame(maxHeight: .infinity)
                if showsWays { waysRow }
            }
            .padding(.horizontal, 24)
            .padding(.top, 8)
            .padding(.bottom, 22)
        }
    }

    private var isDownloading: Bool {
        if case .downloading = state.imageStatus { return true }
        return false
    }

    private var isReading: Bool {
        if case .reading = state.imageStatus { return true }
        return false
    }

    private var showsWays: Bool {
        screen.mode == .write && state.step == .image && state.kind != .clone && !screen.url.open && !isDownloading && !isReading
    }

    // Slot 1 -------------------------------------------------------------

    @ViewBuilder private var imageSlot: some View {
        if state.kind == .clone {
            FlashSlot(number: 1, title: LuskoToolWords.text("Drive to copy"), reached: true,
                      change: state.step == .image ? (title: LuskoToolWords.text("Back"), action: actions.changeImage)
                                                   : (title: LuskoToolWords.text("Change"), action: actions.beginClone)) {
                if state.step == .image {
                    LuskoFlashCloneSourceList(state: state, actions: actions, compact: true)
                } else if let source = state.cloneSource {
                    cloneSourceSummary(source)
                }
            }
        } else if state.step == .image {
            FlashSlot(number: 1, title: isRestore ? LuskoToolWords.text("Backup") : LuskoToolWords.text("Image"), reached: true) {
                switch state.imageStatus {
                case .reading(let bytes):
                    readingView(bytes: bytes)
                case .downloading(let received, let total):
                    LuskoFlashDownloadingView(address: screen.url.trimmedAddress, received: received, total: total,
                                              cancel: actions.changeImage)
                default:
                    if case .failed(let why) = state.imageStatus {
                        FlashNoticeRow(notice: FlashNotice(kind: .unsupportedDrive, severity: .blocking,
                                                           title: isRestore ? LuskoToolWords.text("This backup cannot be used")
                                                               : (screen.url.open ? LuskoToolWords.text("The download did not work") : LuskoToolWords.text("This image cannot be used")),
                                                           detail: why))
                    }
                    if isRestore {
                        LuskoFlashDropZone(title: LuskoFlashStrings.dropBackup, button: LuskoFlashStrings.chooseBackup,
                                           caption: LuskoFlashStrings.backupFormats, symbol: "arrow.counterclockwise.circle",
                                           onDrop: actions.drop, onChoose: actions.chooseImage, fillsHeight: true)
                    } else {
                        LuskoFlashDropZone(onDrop: actions.drop, onChoose: actions.chooseImage, fillsHeight: true)
                    }
                }
            }
        } else {
            FlashSlot(number: 1, title: isRestore ? LuskoToolWords.text("Backup") : LuskoToolWords.text("Image"), reached: true,
                      change: (title: LuskoToolWords.text("Change"), action: actions.changeImage)) {
                if let image = state.image { imageSummary(image) }
            }
        }
    }

    private func readingView(bytes: UInt64) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ProgressView().controlSize(.small)
            Text(isRestore ? LuskoFlashStrings.readingBackup : LuskoFlashStrings.readingImage)
                .font(.system(size: 14, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
            Text(bytes > 0 ? String(format: LuskoToolWords.text("%@ read"), FlashFormat.bytes(bytes))
                           : (isRestore ? LuskoFlashStrings.readingBackupDetail : LuskoFlashStrings.readingImageDetail))
                .font(.system(size: 12)).foregroundStyle(LuskoTheme.muted).monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func imageSummary(_ image: FlashImageSummary) -> some View {
        let tags = FlashWindowCopy.traitTags(image.traits).map { (text: $0, color: LuskoTheme.muted) }
            + FlashRestoreCopy.tags(image.restore).map { (text: $0.text, color: LuskoFlashPalette.color($0.tone)) }
        let meta = [FlashFormat.bytes(image.bytes), FlashWindowCopy.origin(image)].compactMap { $0 }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 12) {
            FlashBigTile(symbol: image.restore != nil ? "arrow.counterclockwise.circle" : flashImageSymbol(image.kind),
                         badge: FlashWindowCopy.badge(name: image.name))
            VStack(alignment: .leading, spacing: 3) {
                Text(image.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
                    .lineLimit(3).truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(image.name)
                Text(meta).font(.system(size: 12.5)).foregroundStyle(LuskoTheme.muted).lineLimit(1).truncationMode(.middle)
                if let provenance = FlashRestoreCopy.provenance(image.restore?.meta) {
                    Text(provenance).font(.system(size: 12)).foregroundStyle(LuskoTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !tags.isEmpty {
                FlashTagFlow(tags: tags)
            }
            Spacer(minLength: 0)
            if image.notices.isEmpty {
                Text(LuskoToolWords.text("Flash read the whole image before offering a drive."))
                    .font(.system(size: 12)).foregroundStyle(LuskoTheme.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(image.notices) { FlashNoticeRow(notice: $0) }
            }
        }
    }

    private func cloneSourceSummary(_ source: FlashDriveRow) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            FlashBigTile(symbol: flashDriveSymbol(source.facts), badge: nil)
            VStack(alignment: .leading, spacing: 3) {
                Text(source.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
                Text(FlashDriveMeta.line(source)).font(.system(size: 12.5)).foregroundStyle(LuskoTheme.muted)
            }
            FlashTag(text: LuskoToolWords.text("Read, not changed"), color: LuskoTheme.ok)
            Spacer(minLength: 0)
        }
    }

    // Slot 2 -------------------------------------------------------------

    private var driveReached: Bool { state.step == .drive || state.step == .confirm }

    @ViewBuilder private var driveSlot: some View {
        let count = state.selectedDrives.count
        FlashSlot(number: 2, title: count > 1 ? String(format: LuskoToolWords.text("Drives · %d chosen"), count) : LuskoToolWords.text("Drive"), reached: driveReached,
                  trailing: driveReached ? AnyView(refreshButton) : nil) {
            if !driveReached {
                Text(state.kind == .clone ? LuskoToolWords.text("Choose the drive to copy first. Then the drives it can be copied onto appear here.")
                                          : String(format: LuskoToolWords.text("Choose %@ first. Then the drives you can write to appear here."), isRestore ? LuskoToolWords.text("a backup") : LuskoToolWords.text("an image")))
                    .font(.system(size: 12.5)).foregroundStyle(LuskoTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                neverListedNote
            } else {
                if let notice = state.notice { FlashStatusLine(tone: .caution, text: notice) }
                if let message = state.rowsMessage {
                    FlashNoticeRow(notice: FlashNotice(kind: .unsupportedDrive, severity: .blocking, title: LuskoToolWords.text("No drives offered"), detail: message))
                } else if state.rows.isEmpty {
                    Text(LuskoFlashStrings.noDrives).font(.system(size: 12.5)).foregroundStyle(LuskoTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ScrollView {
                        VStack(spacing: 6) {
                            ForEach(state.rows) { row in
                                FlashDriveSlotRow(row: row, mark: FlashDriveSelection.mark(row, selected: state.selectedDrives),
                                                  action: { actions.toggle(row.id) })
                            }
                        }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(maxHeight: .infinity, alignment: .top)
                }
                if state.rowsMessage != nil || state.rows.isEmpty { Spacer(minLength: 0) }
                neverListedNote
            }
        }
    }

    private var refreshButton: some View {
        HStack(spacing: 6) {
            if state.scanning { ProgressView().controlSize(.mini) }
            Button(action: actions.refresh) {
                Image(systemName: "arrow.clockwise").font(.system(size: 11.5, weight: .semibold))
                    .frame(width: 22, height: 22).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(LuskoTheme.accentInk)
            .help(LuskoFlashStrings.refresh)
            .accessibilityLabel(LuskoFlashStrings.refresh)
        }
    }

    private var neverListedNote: some View {
        Text(LuskoToolWords.text("Your Mac’s own disks are never listed. Choose up to 8."))
            .font(.system(size: 11.5)).foregroundStyle(LuskoTheme.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    // Slot 3 -------------------------------------------------------------

    @ViewBuilder private var writeSlot: some View {
        let offer = state.expandOffer
        FlashSlot(number: 3, title: state.kind == .clone ? LuskoToolWords.text("Copy") : (isRestore ? LuskoToolWords.text("Restore") : LuskoToolWords.text("Write")), reached: driveReached && !state.selectedDrives.isEmpty) {
            if driveReached, let headline = FlashWindowCopy.writeHeadline(kind: state.kind, bytes: state.payloadBytes, drives: state.selectedRows) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(headline.0)
                    Text(headline.1).lineLimit(2)
                }
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(LuskoTheme.ink)
                .fixedSize(horizontal: false, vertical: true)
                Text(state.selectedRows.count == 1 ? LuskoToolWords.text("Everything on it is replaced.") : LuskoToolWords.text("Everything on each one is replaced."))
                    .font(.system(size: 12)).foregroundStyle(LuskoTheme.muted)
            } else {
                Text(driveReached ? LuskoToolWords.text("Choose a drive. Flash then shows exactly what it will write, and where.")
                                  : LuskoToolWords.text("Nothing to write yet."))
                    .font(.system(size: 12.5)).foregroundStyle(LuskoTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            VStack(alignment: .leading, spacing: 0) {
                FlashOptionLine {
                    Toggle(LuskoFlashStrings.verify, isOn: Binding(get: { state.verify }, set: actions.setVerify))
                        .toggleStyle(LuskoSwitchStyle())
                        .font(.system(size: 13))
                }
                .help(LuskoFlashStrings.verifyNote)
                if driveReached, offer.available {
                    FlashOptionLine {
                        Toggle(isOn: Binding(get: { state.expandOn }, set: actions.setExpand)) {
                            Text(LuskoFlashStrings.expandTitle).font(.system(size: 12.5))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .toggleStyle(LuskoSwitchStyle())
                    }
                    .help(LuskoFlashStrings.expandDetail)
                }
                if driveReached, let notice = offer.notice {
                    FlashNoticeRow(notice: notice).padding(.vertical, 6)
                }
            }
            Button(action: actions.next) {
                Label(FlashScreenCopy.startButton(kind: state.kind), systemImage: "externaldrive.badge.plus")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(FlashBigButtonStyle())
            .disabled(!driveReached || !state.canChooseDrive)
            .padding(.top, 6)
            .accessibilityIdentifier("flash.window.write")
        }
    }

    // Ways in --------------------------------------------------------------

    private var waysRow: some View {
        HStack(spacing: 10) {
            FlashWayTile(symbol: "globe", title: LuskoFlashStrings.fromURLTitle, detail: LuskoFlashStrings.fromURLDetail,
                         action: actions.openURL)
            FlashWayTile(symbol: "rectangle.on.rectangle", title: LuskoFlashStrings.cloneTitle, detail: LuskoFlashStrings.cloneDetail,
                         action: actions.beginClone)
        }
    }

    // MARK: Result

    private var resultScreen: some View {
        let outcome = state.outcome
        let tone: BackupResultTone = {
            switch outcome?.kind {
            case .success: return .success
            case .ejectFailed, .cancelled, .notAuthorised, .partial, .notExpanded: return .caution
            default: return .failure
            }
        }()
        return GeometryReader { geo in ScrollView {
            VStack(spacing: 22) {
                FlashRouteStrip(state: state, verify: state.tracker?.verify ?? state.verify, expand: state.tracker?.expand ?? state.expandOn)
                Spacer(minLength: 0)
                VStack(spacing: 14) {
                    FlashResultHeader(tone: tone, title: FlashScreenCopy.resultTitle(kind: state.kind, outcome: outcome),
                                      detail: FlashScreenCopy.resultDetail(kind: state.kind, outcome: outcome,
                                                                           expanded: state.tracker?.expand == true))
                    if let label = state.activeLabel, outcome?.devices.isEmpty != false {
                        Text(label).font(.system(size: 12)).foregroundStyle(LuskoTheme.muted)
                    }
                    if let devices = outcome?.devices, !devices.isEmpty {
                        VStack(spacing: 6) { ForEach(devices) { FlashDeviceResultRow(device: $0) } }
                            .frame(maxWidth: 560)
                    }
                    Button(FlashScreenCopy.resultButton(kind: state.kind, success: outcome?.isSuccess == true), action: actions.reset)
                        .buttonStyle(.luskoProminent)
                        .controlSize(.large)
                        .padding(.top, 4)
                }
                .padding(.vertical, 26)
                .padding(.horizontal, 20)
                .frame(maxWidth: .infinity)
                .luskoCardBackground(radius: FlashWindowMetrics.radius)
                Spacer(minLength: 0)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 24)
            .padding(.top, 8)
            .padding(.bottom, 22)
            // The outcome sits a little above the middle of the window, not stuck under the strip.
            .frame(minHeight: geo.size.height)
        }
        .scrollBounceBehavior(.basedOnSize) }
    }
}

// MARK: - Title bar

/// Sits in the transparent title bar, beside the traffic lights and left of the window's gear: the app's tile and
/// name, the modes in the middle, the log.
struct LuskoFlashTitleBar: View {
    let mode: FlashPageMode
    let locked: Bool
    var showsModes = true
    var actions = LuskoFlashActions()

    var body: some View {
        ZStack {
            HStack(spacing: 8) {
                LuskoAppTile(symbolName: "externaldrive.badge.plus")
                Text(LuskoToolWords.text("Flash")).font(.system(size: 13, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button(action: actions.showLog) {
                    Image(systemName: "list.bullet").font(.system(size: 13, weight: .medium))
                        .frame(width: 26, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(LuskoTheme.muted)
                .help(LuskoToolWords.text("Show the Flash log"))
                .accessibilityLabel(LuskoToolWords.text("Flash log"))
            }
            if showsModes {
                FlashModeSwitcher(mode: mode, locked: locked, select: actions.setMode)
            }
        }
        .padding(.leading, FlashWindowMetrics.lightsInset)
        .padding(.trailing, FlashWindowMetrics.gearInset)
        .frame(height: FlashWindowMetrics.titleBarHeight)
        .padding(.bottom, 8)
    }
}

/// The four modes as one pill: the chosen one raised on the well, like the mockup's title bar.
struct FlashModeSwitcher: View {
    let mode: FlashPageMode
    let locked: Bool
    let select: (FlashPageMode) -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 2) {
            ForEach(FlashPageMode.allCases) { option in
                let on = option == mode
                Button { if !locked { select(option) } } label: {
                    Text(option.title)
                        .font(.system(size: 12, weight: on ? .semibold : .medium))
                        .foregroundStyle(on ? LuskoTheme.ink : LuskoTheme.ink2)
                        .lineLimit(1)
                        .padding(.horizontal, 11)
                        .frame(height: 22)
                        .background(Capsule(style: .continuous)
                            .fill(on ? LuskoTheme.surface : Color.clear)
                            .shadow(color: LuskoTheme.cardShadow.opacity(on ? LuskoTheme.cardShadowOpacity(colorScheme) * 2 : 0),
                                    radius: 1.5, y: 1))
                        .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                // Locked during a job: the chosen mode stays readable, the others fade and do nothing.
                .disabled(locked && !on)
                .opacity(locked && !on ? 0.5 : 1)
                .accessibilityLabel(option.title)
                .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
            }
        }
        .padding(2)
        .background(Capsule(style: .continuous).fill(LuskoTheme.well))
        .help(locked ? LuskoToolWords.text("Finish or cancel the current job to switch.") : "")
        .fixedSize()
    }
}

// MARK: - Progress screen

struct LuskoFlashProgressScreen: View {
    let state: FlashFlowState
    let speeds: FlashSpeedHistory
    var actions = LuskoFlashActions()

    private var tracker: FlashProgressTracker? { state.tracker }

    private var targetNames: [String] {
        let names = state.selectedRows.map(\.name)
        if !names.isEmpty { return names }
        return state.activeLabel.map { [$0.components(separatedBy: ", ").first ?? $0] } ?? []
    }

    private var targetText: String {
        targetNames.count == 1 ? targetNames[0] : String(format: LuskoToolWords.text("%d drives"), targetNames.count)
    }

    var body: some View {
        let locked = tracker?.canCancel == false
        VStack(alignment: .leading, spacing: 18) {
            FlashRouteStrip(state: state, verify: tracker?.verify ?? state.verify, expand: tracker?.expand ?? state.expandOn)
            hero
            if let tracker, !FlashWindowCopy.lanes(tracker).isEmpty {
                FlashLanes(lanes: FlashWindowCopy.lanes(tracker))
            }
            if speeds.samples.count >= 3 {
                FlashSpeedChart(history: speeds)
            }
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle").font(.system(size: 13, weight: .medium))
                        .foregroundStyle(LuskoTheme.accentInk).accessibilityHidden(true)
                    Text(FlashWindowCopy.keepPluggedIn(targetNames))
                        .font(.system(size: 13)).foregroundStyle(LuskoTheme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    if tracker?.canSkipValidation == true {
                        Button(LuskoFlashStrings.skipValidation, action: actions.skipValidation)
                            .disabled(state.cancelling)
                    }
                    Button(state.cancelling ? LuskoToolWords.text("Cancelling…") : LuskoFlashStrings.cancel, action: actions.cancel)
                        .disabled(state.cancelling || locked)
                        .accessibilityIdentifier("flash.window.cancel")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(LuskoTheme.accentSoft))
                if locked {
                    Text(FlashScreenCopy.cancelLockedDuringResize).font(.system(size: 11.5)).foregroundStyle(LuskoTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 6)
        .padding(.bottom, 22)
    }

    @ViewBuilder private var hero: some View {
        HStack(alignment: .bottom, spacing: 24) {
            VStack(alignment: .leading, spacing: 10) {
                if let fraction = tracker?.fraction, !state.cancelling {
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text("\(FlashWindowCopy.percent(fraction))")
                            .font(.system(size: 92, weight: .light))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                        Text("%").font(.system(size: 38, weight: .light)).foregroundStyle(LuskoTheme.ink2)
                    }
                    .foregroundStyle(LuskoTheme.ink)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(String(format: LuskoToolWords.text("%@ percent"), "\(FlashWindowCopy.percent(fraction))"))
                } else {
                    HStack(spacing: 12) {
                        ProgressView().controlSize(.regular)
                        Text(state.cancelling ? LuskoToolWords.text("Cancelling…") : (tracker?.statusText ?? LuskoFlashStrings.preparing))
                            .font(.system(size: 28, weight: .light)).foregroundStyle(LuskoTheme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.top, 18)
                }
                if let tracker, !state.cancelling {
                    let line = FlashWindowCopy.heroLine(tracker, target: targetText)
                    if !line.rest.isEmpty, tracker.fraction != nil {
                        (Text(line.verb).fontWeight(.semibold).foregroundColor(LuskoTheme.ink) + Text(" " + line.rest))
                            .font(.system(size: 16)).foregroundStyle(LuskoTheme.ink2).monospacedDigit()
                            .lineLimit(1).truncationMode(.middle)
                    }
                }
            }
            Spacer(minLength: 0)
            if let tracker, !state.cancelling, tracker.fraction != nil {
                HStack(alignment: .bottom, spacing: 26) {
                    if let speed = FlashFormat.speed(bytesPerSecond: tracker.bytesPerSecond) {
                        FlashStat(label: LuskoToolWords.text("Speed"), text: speed)
                    }
                    if let left = FlashWindowCopy.timeLeft(seconds: tracker.etaSeconds) {
                        FlashStat(label: LuskoToolWords.text("Time left"), text: left)
                    }
                    if let then = FlashWindowCopy.then(tracker) {
                        FlashStat(label: LuskoToolWords.text("Then"), text: then.title, small: then.detail)
                    }
                }
                .padding(.bottom, 6)
            }
        }
    }
}

/// One figure beside the big number: a small label over a medium value, its unit set smaller.
struct FlashStat: View {
    let label: String
    let text: String
    var small: String? = nil

    private static let units: Set<String> = ["B/s", "KB/s", "MB/s", "GB/s", "min", "h"]

    var body: some View {
        let (value, unit): (String, String?) = {
            if let small { return (text, small) }
            guard let space = text.lastIndex(of: " ") else { return (text, nil) }
            let tail = String(text[text.index(after: space)...])
            return Self.units.contains(tail) ? (String(text[..<space]), tail) : (text, nil)
        }()
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.system(size: 11.5, weight: .medium)).foregroundStyle(LuskoTheme.muted)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value).font(.system(size: 21, weight: .medium)).foregroundStyle(LuskoTheme.ink).monospacedDigit()
                if let unit {
                    Text(unit).font(.system(size: 12.5, weight: .medium)).foregroundStyle(LuskoTheme.muted)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Write, then validate, then grow: one bar each, sized by how long each usually takes.
struct FlashLanes: View {
    let lanes: [FlashLane]

    var body: some View {
        GeometryReader { geo in
            let gap: CGFloat = 8
            let weights = lanes.map(\.weight).reduce(0, +)
            let width = max(0, geo.size.width - gap * CGFloat(max(0, lanes.count - 1)))
            HStack(alignment: .top, spacing: gap) {
                ForEach(lanes) { lane in
                    VStack(alignment: .leading, spacing: 8) {
                        Capsule(style: .continuous).fill(LuskoTheme.well)
                            .overlay(alignment: .leading) {
                                GeometryReader { bar in
                                    Capsule(style: .continuous).fill(LuskoTheme.accent)
                                        .frame(width: lane.fraction > 0 ? max(14, bar.size.width * lane.fraction) : 0)
                                        .animation(.easeOut(duration: 0.3), value: lane.fraction)
                                }
                            }
                            .frame(height: 14)
                        HStack(spacing: 6) {
                            Text(lane.title).font(.system(size: 12, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
                            Spacer(minLength: 4)
                            Text(lane.caption).font(.system(size: 12)).foregroundStyle(LuskoTheme.muted)
                                .monospacedDigit().lineLimit(1)
                        }
                    }
                    .frame(width: weights > 0 ? width * lane.weight / weights : 0)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .frame(height: 38)
    }
}

/// The write speed over the last minute: one bar a second, newest on the right, two round gridlines.
struct FlashSpeedChart: View {
    let history: FlashSpeedHistory

    var body: some View {
        let top = history.scaleTop
        let slots = Array(repeating: Double?.none, count: max(0, FlashSpeedHistory.capacity - history.samples.count))
            + history.samples.map { Optional($0) }
        VStack(alignment: .leading, spacing: 14) {
            Text(LuskoToolWords.text("Write speed, last minute")).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
            // The chart takes whatever height the window leaves it, so a tall window shows a taller chart rather
            // than a gap above the footer.
            GeometryReader { geo in
                let height = geo.size.height
                ZStack(alignment: .topLeading) {
                    VStack(spacing: 0) {
                        gridline(FlashFormat.speed(bytesPerSecond: top) ?? "")
                        Spacer(minLength: 0)
                        gridline(FlashFormat.bytes(UInt64(top / 2)).components(separatedBy: " ").first ?? "")
                        Spacer(minLength: 0)
                    }
                    HStack(alignment: .bottom, spacing: 3) {
                        ForEach(Array(slots.enumerated()), id: \.offset) { _, sample in
                            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                .fill(sample == nil ? Color.clear : LuskoTheme.accent)
                                .frame(maxWidth: .infinity)
                                .frame(height: max(sample == nil ? 0 : 2, height * CGFloat(min(1, (sample ?? 0) / top))))
                        }
                    }
                    .padding(.trailing, 60)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
            .frame(minHeight: 64, maxHeight: 220)
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .luskoCardBackground(radius: FlashWindowMetrics.radius)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(LuskoToolWords.text("Write speed over the last minute"))
    }

    private func gridline(_ label: String) -> some View {
        HStack(spacing: 6) {
            FlashDashLine().stroke(LuskoTheme.line, style: StrokeStyle(lineWidth: 1, dash: [3, 3])).frame(height: 1)
            Text(label).font(.system(size: 10.5)).foregroundStyle(LuskoTheme.muted).monospacedDigit()
                .fixedSize().frame(width: 52, alignment: .trailing)
        }
        .frame(height: 1)
    }
}

/// A horizontal line through the middle of its frame, for the chart's dashed gridlines.
struct FlashDashLine: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return path
    }
}

/// Image → drive → what happens after, in one strip across the top of the progress and result screens.
struct FlashRouteStrip: View {
    let state: FlashFlowState
    let verify: Bool
    let expand: Bool

    var body: some View {
        let finish = FlashWindowCopy.finishStep(verify: verify, expand: expand)
        HStack(spacing: 10) {
            source
            arrow
            target
            arrow
            step(symbol: "checkmark.circle", title: finish.title, detail: finish.detail)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .luskoCardBackground(radius: FlashWindowMetrics.radius)
    }

    @ViewBuilder private var source: some View {
        if state.kind == .clone, let source = state.cloneSource {
            step(symbol: flashDriveSymbol(source.facts), title: source.name, detail: FlashDriveMeta.line(source))
        } else if let image = state.image {
            step(symbol: image.restore != nil ? "arrow.counterclockwise.circle" : flashImageSymbol(image.kind),
                 title: image.name, detail: "\(FlashFormat.bytes(image.bytes)) · \(flashKindName(image.kind))")
        } else {
            step(symbol: "opticaldisc", title: LuskoToolWords.text("Image"), detail: "")
        }
    }

    @ViewBuilder private var target: some View {
        let rows = state.selectedRows
        if rows.count == 1 {
            step(symbol: flashDriveSymbol(rows[0].facts), title: rows[0].name, detail: FlashDriveMeta.line(rows[0]))
        } else if rows.count > 1 {
            step(symbol: "externaldrive", title: String(format: LuskoToolWords.text("%d drives"), rows.count), detail: rows.map(\.name).joined(separator: ", "))
        } else {
            step(symbol: "externaldrive", title: state.activeLabel ?? LuskoToolWords.text("Drive"), detail: "")
        }
    }

    private var arrow: some View {
        Image(systemName: "arrow.right").font(.system(size: 12, weight: .medium)).foregroundStyle(LuskoTheme.muted)
            .accessibilityHidden(true)
    }

    private func step(symbol: String, title: String, detail: String) -> some View {
        HStack(spacing: 11) {
            Image(systemName: symbol).font(.system(size: 16, weight: .regular)).foregroundStyle(LuskoTheme.ink2)
                .frame(width: 34, height: 34)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(LuskoTheme.well))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
                    .lineLimit(1).truncationMode(.middle)
                if !detail.isEmpty {
                    Text(detail).font(.system(size: 11.5)).foregroundStyle(LuskoTheme.muted).lineLimit(1).truncationMode(.tail)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Pieces

enum FlashWindowMetrics {
    /// One radius for every card in the window.
    static let radius: CGFloat = 14
    /// Room for the traffic lights, and for the window's gear on the right.
    static let lightsInset: CGFloat = 82
    static let gearInset: CGFloat = 44
    static let titleBarHeight: CGFloat = 28
}

enum FlashDriveMeta {
    /// "31.9 GB · USB · disk9".
    static func line(_ row: FlashDriveRow) -> String {
        let bus = row.facts.interconnect == "Secure Digital" ? LuskoToolWords.text("SD card") : row.facts.interconnect
        return [row.sizeText, bus.isEmpty ? nil : bus, row.facts.bsdName].compactMap { $0 }.joined(separator: " · ")
    }
}

/// A numbered slot: the number in an amber disc (a well while the slot waits), the title, and an optional link.
struct FlashSlot<Content: View>: View {
    let number: Int
    let title: String
    var reached = true
    var change: (title: String, action: () -> Void)? = nil
    var trailing: AnyView? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text("\(number)")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(reached ? LuskoTheme.onAccent : LuskoTheme.muted)
                    .frame(width: 20, height: 20)
                    .background(Circle().fill(reached ? LuskoTheme.accent : LuskoTheme.well))
                    .accessibilityHidden(true)
                Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(LuskoTheme.muted)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                if let trailing { trailing }
                if let change {
                    Button(change.title, action: change.action)
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(LuskoTheme.accentInk)
                }
            }
            .frame(height: 22)
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 300, maxHeight: .infinity, alignment: .topLeading)
        .luskoCardBackground(radius: FlashWindowMetrics.radius)
    }
}

struct FlashSlotArrow: View {
    var body: some View {
        Image(systemName: "arrow.right")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(LuskoTheme.muted)
            .frame(width: 14)
            .frame(maxHeight: .infinity)
            .accessibilityHidden(true)
    }
}

/// The large tile in a slot, with the file type as a small dark badge.
struct FlashBigTile: View {
    let symbol: String
    let badge: String?

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 27, weight: .light))
            .foregroundStyle(LuskoTheme.ink2)
            .frame(width: 64, height: 64)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(LuskoTheme.well))
            .overlay(alignment: .bottomTrailing) {
                if let badge {
                    Text(badge)
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(LuskoTheme.window)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(LuskoTheme.ink))
                        .offset(x: 10, y: 6)
                }
            }
            .accessibilityHidden(true)
    }
}

/// Outline tags that wrap onto a second line when the slot is narrow.
struct FlashTagFlow: View {
    let tags: [(text: String, color: Color)]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { ForEach(Array(tags.enumerated()), id: \.offset) { FlashTag(text: $0.element.text, color: $0.element.color) } }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(tags.enumerated()), id: \.offset) { FlashTag(text: $0.element.text, color: $0.element.color) }
            }
        }
    }
}

/// A drive in the Drive slot. Chosen, it grows: the red "Will be erased" tag and what is on it today.
struct FlashDriveSlotRow: View {
    let row: FlashDriveRow
    let mark: FlashDriveMark
    var action: () -> Void = {}

    var body: some View {
        let chosen = mark == .chosen
        if mark == .blocked {
            // Not a button: a drive Flash will not offer says why in plain text, at full contrast, rather than as a
            // faded control.
            card(chosen: false) { blockedBody }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(String(format: LuskoToolWords.text("%@, %@, unavailable. %@"), row.label, row.facts.bsdName, row.blockingNotice?.title ?? ""))
        } else {
            Button(action: action) {
                card(chosen: chosen) { chosen ? AnyView(chosenBody) : AnyView(plainBody) }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(row.label), \(row.facts.bsdName)\(chosen ? ", chosen, will be erased" : "")")
            .accessibilityAddTraits(chosen ? .isSelected : [])
        }
    }

    private func card<Body: View>(chosen: Bool, @ViewBuilder _ content: () -> Body) -> some View {
        content()
            .padding(chosen ? 12 : 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(chosen ? LuskoTheme.accentSoft : LuskoTheme.sunk))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(chosen ? LuskoTheme.accent : LuskoTheme.hairline, lineWidth: chosen ? 1.5 : 1))
    }

    private func checkbox(_ on: Bool) -> some View {
        Image(systemName: on ? "checkmark.square.fill" : "square")
            .font(.system(size: 16))
            .foregroundStyle(on ? LuskoTheme.accentInk : LuskoTheme.muted)
            .accessibilityHidden(true)
    }

    private func glyph(size: CGFloat, box: CGFloat, fill: Color) -> some View {
        Image(systemName: flashDriveSymbol(row.facts))
            .font(.system(size: size))
            .foregroundStyle(LuskoTheme.ink2)
            .frame(width: box, height: box)
            .background(RoundedRectangle(cornerRadius: box * 0.27, style: .continuous).fill(fill))
            .accessibilityHidden(true)
    }

    private var nameAndMeta: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(row.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
                .lineLimit(1).truncationMode(.middle)
            Text(FlashDriveMeta.line(row)).font(.system(size: 11.5)).foregroundStyle(LuskoTheme.muted)
                .lineLimit(1).truncationMode(.middle)
        }
    }

    private var warningTags: some View {
        FlashTagFlow(tags: row.warnings.map { (text: $0.title, color: LuskoFlashPalette.caution) })
    }

    /// Chosen: the tile on top, the name and facts at full width, then in red what goes.
    private var chosenBody: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top) {
                glyph(size: 19, box: 42, fill: LuskoTheme.surface)
                Spacer(minLength: 4)
                checkbox(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(row.name).font(.system(size: 14.5, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Text(FlashDriveMeta.line(row)).font(.system(size: 12)).foregroundStyle(LuskoTheme.muted)
                    .lineLimit(1).truncationMode(.middle)
            }
            FlashTag(text: LuskoToolWords.text("Will be erased"), color: LuskoTheme.bad)
            Text(FlashWindowCopy.holds(row.volumes))
                .font(.system(size: 12)).foregroundStyle(LuskoTheme.ink2)
                .fixedSize(horizontal: false, vertical: true)
            if !row.warnings.isEmpty { warningTags }
        }
    }

    private var plainBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                glyph(size: 14, box: 30, fill: LuskoTheme.well)
                nameAndMeta
                Spacer(minLength: 4)
                checkbox(false)
            }
            if !row.warnings.isEmpty { warningTags }
        }
    }

    private var blockedBody: some View {
        HStack(alignment: .top, spacing: 10) {
            glyph(size: 14, box: 30, fill: LuskoTheme.well)
            VStack(alignment: .leading, spacing: 4) {
                nameAndMeta
                if let notice = row.blockingNotice {
                    Text(notice.title).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(LuskoTheme.bad)
                    Text(notice.detail).font(.system(size: 11)).foregroundStyle(LuskoTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

/// One option in the Write slot, on a hairline.
struct FlashOptionLine<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(LuskoTheme.hairline).frame(height: 1)
            content
                .foregroundStyle(LuskoTheme.ink)
                .padding(.vertical, 9)
        }
    }
}

/// The wide amber pill: Write.
struct FlashBigButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(isEnabled ? LuskoTheme.onAccent(for: colorScheme) : LuskoTheme.muted)
            .frame(height: 40)
            .frame(maxWidth: .infinity)
            .background(Capsule(style: .continuous)
                .fill(isEnabled ? LuskoTheme.accent(for: colorScheme) : LuskoTheme.well))
            .opacity(configuration.isPressed ? 0.85 : 1)
            .contentShape(Capsule(style: .continuous))
    }
}

/// Another way in: Flash from a URL, Clone a drive.
struct FlashWayTile: View {
    let symbol: String
    let title: String
    let detail: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                Image(systemName: symbol).font(.system(size: 15)).foregroundStyle(LuskoTheme.ink2)
                    .frame(width: 32, height: 32)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(LuskoTheme.well))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
                    Text(detail).font(.system(size: 11.5)).foregroundStyle(LuskoTheme.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(LuskoTheme.window))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(LuskoTheme.hairline, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// One drive's line on the result screen.
struct FlashDeviceResultRow: View {
    let device: FlashDeviceOutcome

    var body: some View {
        let (symbol, color, tag): (String, Color, String) = {
            switch device.state {
            case .verified: return ("checkmark.circle.fill", LuskoFlashPalette.positive, LuskoToolWords.text("Validated"))
            case .written: return ("checkmark.circle", LuskoFlashPalette.positive, LuskoToolWords.text("Written"))
            case .notExpanded: return ("exclamationmark.triangle.fill", LuskoFlashPalette.caution, LuskoToolWords.text("Not grown"))
            case .failed: return ("xmark.octagon.fill", LuskoFlashPalette.critical, LuskoToolWords.text("Failed"))
            case .unknown: return ("questionmark.circle", LuskoTheme.muted, LuskoToolWords.text("No result"))
            }
        }()
        FlashInset {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: symbol).font(.system(size: 15)).foregroundStyle(color).padding(.top, 1).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(device.label).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                        Text(device.dev).font(.system(size: 11)).foregroundStyle(LuskoTheme.muted)
                        Spacer(minLength: 4)
                        FlashTag(text: tag, color: color)
                    }
                    Text(device.detail).font(.system(size: 11)).foregroundStyle(LuskoTheme.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}
