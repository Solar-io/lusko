// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, slices I5 and I7.7. The Flash Settings page and its confirm sheet, as PRESENTATIONAL views. APP-ONLY.
//
// They take a `FlashScreen` (decided by the test-linked coordinators) and a bag of closures. They read no
// singleton, start nothing and touch no file, so the fixture renderer (`Tools/lusko-flash-render.sh`) compiles them
// on their own and draws every state without a drive, a password or a helper. The live wiring is
// `LuskoFlashSurface.swift` and `Live/LuskoFlashLive.swift`.
//
// LOOK. The same native grouped Form as the other Lusko pages: a segmented switcher on top (Write image, Back up,
// Restore, Disks), then one rounded card per step, the single system accent, outline tags for status, colour only
// where it means something. Tag and message colours are darkened in light mode and lightened in dark mode so small
// text keeps 4.5:1 contrast on the card. Back up, Disks and the log live in the sibling files.

import SwiftUI
import UniformTypeIdentifiers

// MARK: - Colour

enum LuskoFlashPalette {
    // Lusko's status colours, so Flash's green, amber and red are the ones every other page uses.
    static var positive: Color { LuskoTheme.ok }
    static var caution: Color { LuskoTheme.warn }
    static var critical: Color { LuskoTheme.bad }

    static func color(_ severity: FlashSeverity) -> Color { severity == .blocking ? critical : caution }

    static func color(_ tone: FlashTagTone) -> Color {
        switch tone {
        case .positive: return positive
        case .caution: return caution
        case .critical: return critical
        case .neutral: return .secondary
        case .accent: return .accentColor
        }
    }

    static func color(_ tone: BackupResultTone) -> Color {
        switch tone {
        case .success: return positive
        case .caution: return caution
        case .failure: return critical
        }
    }

    static func symbol(_ tone: BackupResultTone) -> String {
        switch tone {
        case .success: return "checkmark.circle.fill"
        case .caution: return "exclamationmark.triangle.fill"
        case .failure: return "xmark.octagon.fill"
        }
    }
}

// MARK: - Actions

struct LuskoFlashActions {
    // Write image and Restore (one coordinator)
    var chooseImage: () -> Void = {}
    var drop: (URL) -> Void = { _ in }
    var changeImage: () -> Void = {}
    var refresh: () -> Void = {}
    var select: (String?) -> Void = { _ in }
    var toggle: (String) -> Void = { _ in }
    var setVerify: (Bool) -> Void = { _ in }
    var setExpand: (Bool) -> Void = { _ in }
    var next: () -> Void = {}
    var back: () -> Void = {}
    var setTyped: (String) -> Void = { _ in }
    var start: () -> Void = {}
    var cancel: () -> Void = {}
    var skipValidation: () -> Void = {}
    var reset: () -> Void = {}
    var setOptions: (FlashOptions) -> Void = { _ in }
    // Page
    var setMode: (FlashPageMode) -> Void = { _ in }
    var showLog: () -> Void = {}
    /// Present only while Flash is unavailable because the app is outside /Applications.
    var moveToApplications: (() -> Void)? = nil
    // URL source and clone
    var openURL: () -> Void = {}
    var closeURL: () -> Void = {}
    var setURL: (FlashURLDraft) -> Void = { _ in }
    var download: () -> Void = {}
    var beginClone: () -> Void = {}
    var chooseCloneSource: (String) -> Void = { _ in }
    // The other screens
    var backup = LuskoFlashBackupActions()
    var disks = LuskoFlashDisksActions()
}

// MARK: - Small pieces (shared by every Flash screen)

/// A square tile with a symbol, tinted by tone.
struct FlashTile: View {
    let symbol: String
    /// The glyph's colour. None is Lusko's amber tile: amber ink on the soft amber wash.
    var tint: Color? = nil
    var size: CGFloat = 36

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
            .fill(tint?.opacity(0.12) ?? LuskoTheme.accentSoft)
            .frame(width: size, height: size)
            .overlay(Image(systemName: symbol).font(.system(size: size * 0.46, weight: .medium))
                .foregroundStyle(tint ?? LuskoTheme.accentInk))
            .accessibilityHidden(true)
    }
}

/// The outline tag, same construction as Cloud Mount's.
struct FlashTag: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 9.5, weight: .semibold))
            .tracking(0.5)
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2.5)
            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(color.opacity(0.75), lineWidth: 1))
            .accessibilityLabel(text)
    }
}

struct FlashNoticeRow: View {
    let notice: FlashNotice

    var body: some View {
        let color = LuskoFlashPalette.color(notice.severity)
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: notice.severity == .blocking ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 12))
                .foregroundStyle(color)
                .padding(.top, 1)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(notice.title).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(color)
                Text(notice.detail).font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }
}

/// A one-line status message with an icon: ok (green tick), caution, blocking.
struct FlashStatusLine: View {
    enum Tone { case ok, caution, blocking }
    let tone: Tone
    let text: String

    var body: some View {
        let (symbol, color): (String, Color) = {
            switch tone {
            case .ok: return ("checkmark.circle.fill", LuskoFlashPalette.positive)
            case .caution: return ("exclamationmark.triangle.fill", LuskoFlashPalette.caution)
            case .blocking: return ("xmark.octagon.fill", LuskoFlashPalette.critical)
            }
        }()
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol).font(.system(size: 12)).foregroundStyle(color).padding(.top, 1).accessibilityHidden(true)
            Text(text).font(.system(size: 11.5)).foregroundStyle(tone == .ok ? LuskoTheme.muted : color)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}

/// The list of phases under a progress bar.
struct FlashPhaseList: View {
    let rows: [(title: String, state: FlashPhaseState)]

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 8) {
                    FlashPhaseIcon(state: row.state)
                    Text(row.title).font(.system(size: 12, weight: row.state == .active ? .semibold : .regular))
                        .foregroundStyle(row.state == .pending ? LuskoTheme.muted : LuskoTheme.ink)
                }
            }
        }
    }
}

struct FlashPhaseIcon: View {
    let state: FlashPhaseState

    var body: some View {
        switch state {
        case .done:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(LuskoFlashPalette.positive).font(.system(size: 14))
        case .active:
            ProgressView().controlSize(.mini).frame(width: 14, height: 14)
        case .pending:
            Image(systemName: "circle").foregroundStyle(LuskoTheme.line).font(.system(size: 14))
        }
    }
}

/// The four-step header.
struct FlashStepHeader: View {
    let titles: [String]
    let marks: [FlashStepMark]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(titles.enumerated()), id: \.offset) { index, title in
                let mark = index < marks.count ? marks[index] : .pending
                HStack(spacing: 6) {
                    ZStack {
                        Circle().fill(fill(mark)).frame(width: 20, height: 20)
                        switch mark {
                        case .failed:
                            Image(systemName: "exclamationmark").font(.system(size: 10, weight: .bold)).foregroundStyle(LuskoTheme.surface)
                        case .done:
                            Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(LuskoTheme.surface)
                        case .active, .pending:
                            Text("\(index + 1)").font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(mark == .active ? LuskoTheme.onAccent : LuskoTheme.muted)
                        }
                    }
                    Text(title).font(.system(size: 12, weight: mark == .active ? .semibold : .regular))
                        .foregroundStyle(mark == .pending ? LuskoTheme.muted : LuskoTheme.ink)
                        .lineLimit(1).fixedSize()
                }
                if index < titles.count - 1 {
                    Rectangle().fill(LuskoTheme.line).frame(height: 1).padding(.horizontal, 8)
                }
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private func fill(_ mark: FlashStepMark) -> Color {
        switch mark {
        case .done: return LuskoFlashPalette.positive
        case .active: return LuskoTheme.accent
        case .failed: return LuskoFlashPalette.caution
        case .pending: return LuskoTheme.well
        }
    }
}

/// A rounded, softly filled box used for rows and sub-cards inside a card.
struct FlashInset<Content: View>: View {
    var selected = false
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(selected ? LuskoTheme.accentSoft : LuskoTheme.sunk))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(selected ? LuskoTheme.accent : LuskoTheme.hairline, lineWidth: selected ? 1.5 : 1))
    }
}

/// The big centred result block (icon, title, sentence).
struct FlashResultHeader: View {
    let tone: BackupResultTone
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: LuskoFlashPalette.symbol(tone)).font(.system(size: 38))
                .foregroundStyle(LuskoFlashPalette.color(tone)).accessibilityHidden(true)
            Text(title).font(.system(size: 16, weight: .semibold)).multilineTextAlignment(.center)
            Text(detail).font(.system(size: 12.5)).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 480)
        }
        .frame(maxWidth: .infinity)
    }
}

func flashDriveSymbol(_ facts: FlashDriveFacts) -> String {
    if facts.interconnect == "Secure Digital" { return "sdcard" }
    if facts.interconnect == "Virtual Interface" { return "opticaldiscdrive" }
    return facts.location == "Internal" ? "internaldrive" : "externaldrive"
}

func flashImageSymbol(_ kind: FlashSourceKind) -> String {
    switch kind {
    case .raw, .dmg: return "opticaldisc"
    case .gzip, .bzip2, .xz, .zip, .archive: return "doc.zipper"
    }
}

func flashKindName(_ kind: FlashSourceKind) -> String {
    switch kind {
    case .raw: return LuskoToolWords.text("raw image")
    case .gzip: return "gzip"
    case .bzip2: return "bzip2"
    case .xz: return "xz"
    case .zip: return "zip"
    case .dmg: return LuskoToolWords.text("disk image")
    case .archive: return LuskoToolWords.text("archive")
    }
}

// MARK: - Page

struct LuskoFlashPageView: View {
    let screen: FlashScreen
    let options: FlashOptions
    var unavailable: String?
    var actions = LuskoFlashActions()
    /// False in the fixture renderer, where a sheet cannot be drawn into an off-screen window.
    var presentsConfirmSheet = true
    /// `.app` is the flow (the Flash window), `.settings` is the options only (Settings), `.whole` both.
    var part: LuskoAppPart = .whole

    private var state: FlashFlowState { screen.flash }

    var body: some View {
        switch part {
        case .settings:
            settingsForm
        case .app:
            // The Flash window: image, drive and Write side by side; the progress screen while it writes.
            LuskoFlashWindowView(screen: screen, options: options, unavailable: unavailable, actions: actions,
                                 presentsConfirmSheet: presentsConfirmSheet)
        case .whole:
            flowForm
        }
    }

    /// The options, for the Settings page: every row, not just the ones the current mode uses. They stay
    /// readable while a job runs but cannot change, so nothing under a running write moves.
    private var settingsForm: some View {
        Form {
            Section(LuskoFlashStrings.settingsTitle) { optionRows(FlashOptionRows.settingsRows) }
                .disabled(screen.locked)
        }
        .formStyle(.mixer)
    }

    private var flowForm: some View {
        Form {
            if let unavailable {
                Section { unavailableCard(unavailable) }
            } else {
                Section { modeBar }
                switch screen.mode {
                case .write, .restore:
                    Section { FlashStepHeader(titles: FlashScreenCopy.stepTitles(mode: screen.mode, kind: state.kind),
                                              marks: FlashStepIndicator.marks(for: state)) }
                    Section { stepCard }
                case .backup:
                    LuskoFlashBackupSections(state: screen.backup, free: screen.backupFree, actions: actions.backup,
                                             presentsConfirmSheet: presentsConfirmSheet)
                case .disks:
                    LuskoFlashDisksSections(disks: screen.disks, tool: screen.tool, actions: actions.disks)
                }
            }
            if part.showsSettings,
               unavailable != nil || FlashOptionRows.visible(mode: screen.mode, flash: state, backup: screen.backup) {
                Section(LuskoFlashStrings.settingsTitle) { optionRows(FlashOptionRows.rows(mode: screen.mode, kind: state.kind)) }
            }
        }
        .formStyle(.mixer)
        .sheet(isPresented: Binding(
            get: { presentsConfirmSheet && unavailable == nil && (screen.mode == .write || screen.mode == .restore) && state.step == .confirm },
            set: { if !$0 { actions.back() } })) {
            LuskoFlashConfirmSheet(state: state, actions: actions)
        }
    }

    // MARK: header

    private var modeBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Picker(LuskoToolWords.text("Mode"), selection: Binding(get: { screen.mode }, set: actions.setMode)) {
                    ForEach(FlashPageMode.allCases) { mode in Text(mode.title).tag(mode) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .disabled(screen.locked)
                Button(action: actions.showLog) {
                    Label(LuskoToolWords.text("Log"), systemImage: "list.bullet.rectangle")
                }
                .help(LuskoToolWords.text("Show the Flash log"))
            }
            if screen.locked {
                Text(LuskoToolWords.text("Finish or cancel the current job to switch."))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private func unavailableCard(_ text: String) -> some View {
        HStack(spacing: 10) {
            FlashTile(symbol: "externaldrive.badge.xmark", tint: LuskoFlashPalette.caution)
            VStack(alignment: .leading, spacing: 8) {
                Text(text).font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true)
                if let move = actions.moveToApplications {
                    Button(LuskoFlashStrings.moveToApplications, action: move)
                        .buttonStyle(.borderedProminent)
                }
            }
        }
    }

    // MARK: step cards

    @ViewBuilder private var stepCard: some View {
        switch state.step {
        case .image:
            if state.kind == .clone { cloneSourceCard } else { imageCard }
        case .drive, .confirm: driveCard
        case .progress: progressCard
        case .result: resultCard
        }
    }

    private var isRestore: Bool { screen.mode == .restore || state.kind == .restore }

    // Step 1 -----------------------------------------------------------

    @ViewBuilder private var imageCard: some View {
        switch state.imageStatus {
        case .reading(let bytes):
            HStack(spacing: 12) {
                ProgressView().controlSize(.small)
                VStack(alignment: .leading, spacing: 2) {
                    Text(isRestore ? LuskoFlashStrings.readingBackup : LuskoFlashStrings.readingImage).font(.system(size: 13, weight: .semibold))
                    Text(bytes > 0 ? String(format: LuskoToolWords.text("%@ read"), FlashFormat.bytes(bytes)) : (isRestore ? LuskoFlashStrings.readingBackupDetail : LuskoFlashStrings.readingImageDetail))
                        .font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.vertical, 6)
        case .downloading(let received, let total):
            downloadCard(received: received, total: total)
        default:
            VStack(spacing: 12) {
                if case .failed(let why) = state.imageStatus {
                    FlashNoticeRow(notice: FlashNotice(kind: .unsupportedDrive, severity: .blocking,
                                                       title: isRestore ? LuskoToolWords.text("This backup cannot be used") : (screen.url.open ? LuskoToolWords.text("The download did not work") : LuskoToolWords.text("This image cannot be used")),
                                                       detail: why))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if isRestore {
                    LuskoFlashDropZone(title: LuskoFlashStrings.dropBackup, button: LuskoFlashStrings.chooseBackup,
                                       caption: LuskoFlashStrings.backupFormats, symbol: "arrow.counterclockwise.circle",
                                       onDrop: actions.drop, onChoose: actions.chooseImage)
                } else if screen.url.open {
                    urlForm
                } else {
                    LuskoFlashDropZone(onDrop: actions.drop, onChoose: actions.chooseImage)
                    HStack(spacing: 10) {
                        sourceTile(symbol: "globe", title: LuskoFlashStrings.fromURLTitle, detail: LuskoFlashStrings.fromURLDetail,
                                   action: actions.openURL)
                        sourceTile(symbol: "rectangle.on.rectangle", title: LuskoFlashStrings.cloneTitle, detail: LuskoFlashStrings.cloneDetail,
                                   action: actions.beginClone)
                    }
                }
            }
        }
    }

    private func sourceTile(symbol: String, title: String, detail: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            FlashInset {
                HStack(spacing: 10) {
                    FlashTile(symbol: symbol, size: 32)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).font(.system(size: 12.5, weight: .semibold))
                        Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var urlForm: some View {
        LuskoFlashURLForm(draft: screen.url, allowHTTP: options.allowUnencryptedDownloads, actions: actions)
            .padding(.vertical, 4)
    }

    private func downloadCard(received: UInt64, total: UInt64?) -> some View {
        LuskoFlashDownloadingView(address: screen.url.trimmedAddress, received: received, total: total, cancel: actions.changeImage)
            .padding(.vertical, 4)
    }

    private var cloneSourceCard: some View {
        LuskoFlashCloneSourceList(state: state, actions: actions)
            .padding(.vertical, 4)
    }

    // Step 2 -----------------------------------------------------------

    private var driveCard: some View {
        let offer = state.expandOffer
        return VStack(alignment: .leading, spacing: 12) {
            if state.kind == .clone, let source = state.cloneSource {
                cloneSummary(source)
            } else if let image = state.image {
                imageSummary(image)
            }
            HStack(alignment: .firstTextBaseline) {
                Text(LuskoFlashStrings.chooseDrive).font(.system(size: 13, weight: .semibold))
                if state.selectedDrives.count > 1 {
                    FlashTag(text: FlashScreenCopy.chosenCount(state.selectedDrives.count), color: .accentColor)
                }
                Spacer()
                Text(LuskoToolWords.text("Up to 8")).font(.system(size: 11)).foregroundStyle(.secondary)
                if state.scanning { ProgressView().controlSize(.mini) }
                Button(LuskoFlashStrings.refresh, action: actions.refresh).controlSize(.small)
            }
            if let notice = state.notice {
                FlashStatusLine(tone: .caution, text: notice)
            }
            if let message = state.rowsMessage {
                FlashNoticeRow(notice: FlashNotice(kind: .unsupportedDrive, severity: .blocking, title: LuskoToolWords.text("No drives offered"), detail: message))
            } else if state.rows.isEmpty {
                Text(LuskoFlashStrings.noDrives).font(.system(size: 12)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
            } else {
                VStack(spacing: 8) {
                    ForEach(state.rows) { row in
                        LuskoFlashDriveRow(row: row, mark: FlashDriveSelection.mark(row, selected: state.selectedDrives),
                                           radio: false, action: { actions.toggle(row.id) })
                    }
                }
            }
            Divider()
            if offer.available {
                VStack(alignment: .leading, spacing: 3) {
                    Toggle(LuskoFlashStrings.expandTitle, isOn: Binding(get: { state.expandOn }, set: actions.setExpand))
                        .toggleStyle(.checkbox)
                    Text(LuskoFlashStrings.expandDetail).font(.system(size: 10.5)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true).padding(.leading, 20)
                }
            }
            if let notice = offer.notice { FlashNoticeRow(notice: notice) }
            HStack {
                Toggle(LuskoFlashStrings.verify, isOn: Binding(get: { state.verify }, set: actions.setVerify))
                    .toggleStyle(.switch).controlSize(.small)
                Spacer()
                Button(FlashScreenCopy.startButton(kind: state.kind), action: actions.next)
                    .buttonStyle(.luskoProminent)
                    .controlSize(.large)
                    .disabled(!state.canChooseDrive)
            }
            Text(LuskoFlashStrings.verifyNote).font(.system(size: 10.5)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 4)
    }

    private func imageSummary(_ image: FlashImageSummary) -> some View {
        let tags = FlashRestoreCopy.tags(image.restore)
        let origin: String? = {
            if case .url(let address) = image.origin { return address }
            return nil
        }()
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                FlashTile(symbol: image.restore != nil ? "arrow.counterclockwise.circle" : flashImageSymbol(image.kind))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(image.name).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                        ForEach(Array(tags.enumerated()), id: \.offset) { _, tag in
                            FlashTag(text: tag.text, color: LuskoFlashPalette.color(tag.tone))
                        }
                    }
                    Text("\(FlashFormat.bytes(image.bytes)) · \(flashKindName(image.kind))" + (origin.map { " · \($0)" } ?? ""))
                        .font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    if let provenance = FlashRestoreCopy.provenance(image.restore?.meta) {
                        Text(provenance).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer()
                Button(isRestore ? LuskoToolWords.text("Change backup") : LuskoFlashStrings.changeImage, action: actions.changeImage).controlSize(.small)
            }
            ForEach(image.notices) { FlashNoticeRow(notice: $0) }
        }
    }

    private func cloneSummary(_ source: FlashDriveRow) -> some View {
        HStack(spacing: 10) {
            FlashTile(symbol: "rectangle.on.rectangle")
            VStack(alignment: .leading, spacing: 2) {
                Text(String(format: LuskoToolWords.text("Copying %@"), source.name)).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text("\(source.sizeText) · \(source.facts.bsdName) · " + LuskoToolWords.text("it is read, not changed")).font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
            Spacer()
            Button(LuskoToolWords.text("Change drive"), action: actions.beginClone).controlSize(.small)
        }
    }

    // Step 4: progress ---------------------------------------------------

    private var progressCard: some View {
        let tracker = state.tracker
        let locked = tracker?.canCancel == false
        let symbol = state.kind == .clone ? "rectangle.on.rectangle" : (state.kind == .restore ? "arrow.counterclockwise.circle" : "externaldrive.badge.plus")
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                FlashTile(symbol: symbol)
                VStack(alignment: .leading, spacing: 2) {
                    Text(state.cancelling ? LuskoToolWords.text("Cancelling…") : (tracker?.statusText ?? LuskoFlashStrings.preparing))
                        .font(.system(size: 14, weight: .semibold))
                    Text(state.activeLabel ?? "").font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
            }
            if let fraction = tracker?.fraction {
                ProgressView(value: fraction).progressViewStyle(.linear)
            } else {
                ProgressView().progressViewStyle(.linear)
            }
            if let tracker { progressLine(tracker) }
            if let tracker {
                FlashPhaseList(rows: tracker.phases.map { ($0.title, $0.state) })
            }
            HStack {
                Button(LuskoFlashStrings.cancel, action: actions.cancel).disabled(state.cancelling || locked)
                if tracker?.canSkipValidation == true {
                    Button(LuskoFlashStrings.skipValidation, action: actions.skipValidation).disabled(state.cancelling)
                }
                Spacer()
            }
            if locked {
                Text(FlashScreenCopy.cancelLockedDuringResize).font(.system(size: 10.5)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
    }

    private func progressLine(_ tracker: FlashProgressTracker) -> some View {
        var parts: [String] = []
        if tracker.stage == .expanding {
            if tracker.total > 0 { parts.append("\(Int((Double(tracker.done) / Double(tracker.total) * 100).rounded()))%") }
        } else {
            if tracker.total > 0 { parts.append(String(format: LuskoToolWords.text("%@ of %@"), "\(FlashFormat.bytes(tracker.done))", "\(FlashFormat.bytes(tracker.total))")) }
            if let speed = FlashFormat.speed(bytesPerSecond: tracker.bytesPerSecond) { parts.append(speed) }
            if let eta = FlashFormat.duration(seconds: tracker.etaSeconds) { parts.append("\(eta) remaining") }
        }
        return Text(parts.joined(separator: " · ")).font(.system(size: 11.5)).foregroundStyle(.secondary)
            .monospacedDigit()
            .frame(minHeight: 14, alignment: .leading)
    }

    // Result -------------------------------------------------------------

    private var resultCard: some View {
        let outcome = state.outcome
        let tone: BackupResultTone = {
            switch outcome?.kind {
            case .success: return .success
            case .ejectFailed, .cancelled, .notAuthorised, .partial, .notExpanded: return .caution
            default: return .failure
            }
        }()
        return VStack(spacing: 12) {
            FlashResultHeader(tone: tone, title: FlashScreenCopy.resultTitle(kind: state.kind, outcome: outcome),
                              detail: FlashScreenCopy.resultDetail(kind: state.kind, outcome: outcome, expanded: state.tracker?.expand == true))
            if let label = state.activeLabel, outcome?.devices.isEmpty != false {
                Text(label).font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
            if let devices = outcome?.devices, !devices.isEmpty {
                VStack(spacing: 6) { ForEach(devices) { deviceRow($0) } }
                    .frame(maxWidth: 520)
            }
            Button(FlashScreenCopy.resultButton(kind: state.kind, success: outcome?.isSuccess == true), action: actions.reset)
                .buttonStyle(.luskoProminent)
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
    }

    private func deviceRow(_ device: FlashDeviceOutcome) -> some View {
        let (symbol, color, tag): (String, Color, String) = {
            switch device.state {
            case .verified: return ("checkmark.circle.fill", LuskoFlashPalette.positive, LuskoToolWords.text("Validated"))
            case .written: return ("checkmark.circle", LuskoFlashPalette.positive, LuskoToolWords.text("Written"))
            case .notExpanded: return ("exclamationmark.triangle.fill", LuskoFlashPalette.caution, LuskoToolWords.text("Not grown"))
            case .failed: return ("xmark.octagon.fill", LuskoFlashPalette.critical, LuskoToolWords.text("Failed"))
            case .unknown: return ("questionmark.circle", LuskoTheme.muted, LuskoToolWords.text("No result"))
            }
        }()
        return FlashInset {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: symbol).font(.system(size: 15)).foregroundStyle(color).padding(.top, 1).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(device.label).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                        Text(device.dev).font(.system(size: 11)).foregroundStyle(.secondary)
                        Spacer(minLength: 4)
                        FlashTag(text: tag, color: color)
                    }
                    Text(device.detail).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // Options ------------------------------------------------------------

    @ViewBuilder private func optionRows(_ rows: [FlashOptionRow]) -> some View {
        ForEach(rows, id: \.self) { row in
            switch row {
            case .decompressFirst: optionToggle(LuskoFlashStrings.decompressFirstTitle, LuskoFlashStrings.decompressFirstDetail, \.decompressFirst)
            case .notifications: optionToggle(LuskoFlashStrings.notificationsTitle, LuskoFlashStrings.notificationsDetail, \.notifications)
            case .allowHTTP: optionToggle(LuskoFlashStrings.allowHTTPTitle, LuskoFlashStrings.allowHTTPDetail, \.allowUnencryptedDownloads)
            case .keepRaw: optionToggle(LuskoFlashStrings.keepRawTitle, LuskoFlashStrings.keepRawDetail, \.keepUnshrunkImage)
            case .extraFree:
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(LuskoFlashStrings.extraFreeTitle)
                        Spacer()
                        Text(options.shrinkExtraFreeMiB == 0 ? LuskoToolWords.text("None") : "\(options.shrinkExtraFreeMiB) MB")
                            .foregroundStyle(.secondary).monospacedDigit()
                        Stepper("", value: Binding(get: { options.shrinkExtraFreeMiB },
                                                   set: { var o = options; o.shrinkExtraFreeMiB = FlashOptionsStore.clampExtra($0); actions.setOptions(o) }),
                                in: FlashOptions.extraFreeRange, step: FlashOptions.extraFreeStep)
                            .labelsHidden()
                    }
                    Text(LuskoFlashStrings.extraFreeDetail).font(.system(size: 11)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            case .trim:
                VStack(alignment: .leading, spacing: 3) {
                    Toggle(LuskoFlashStrings.trimTitle, isOn: .constant(false)).disabled(true)
                    Text(LuskoFlashStrings.trimUnavailable).font(.system(size: 11)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func optionToggle(_ title: String, _ detail: String, _ key: WritableKeyPath<FlashOptions, Bool>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Toggle(title, isOn: Binding(get: { options[keyPath: key] },
                                        set: { var o = options; o[keyPath: key] = $0; actions.setOptions(o) }))
            Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Drive row

/// One drive. `radio` draws a single-choice circle (clone source, backup source); otherwise a checkbox (targets,
/// where several may be chosen).
struct LuskoFlashDriveRow: View {
    let row: FlashDriveRow
    let mark: FlashDriveMark
    var radio = false
    var action: () -> Void = {}

    var body: some View {
        let chosen = mark == .chosen
        let blocked = mark == .blocked
        return Button(action: action) {
            FlashInset(selected: chosen) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        FlashTile(symbol: flashDriveSymbol(row.facts), tint: blocked ? LuskoTheme.muted : nil)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(row.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                                ForEach(row.warnings) { FlashTag(text: $0.title, color: LuskoFlashPalette.caution) }
                            }
                            Text(subtitle).font(.system(size: 11.5)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: indicator(chosen))
                            .font(.system(size: 17))
                            .foregroundStyle(chosen ? LuskoTheme.accentInk : LuskoTheme.line)
                    }
                    if let notice = row.blockingNotice { FlashNoticeRow(notice: notice).padding(.leading, 46) }
                }
            }
            .opacity(blocked ? 0.75 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(blocked)
        .accessibilityLabel("\(row.label), \(row.facts.bsdName)\(blocked ? ", unavailable" : "")")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func indicator(_ chosen: Bool) -> String {
        radio ? (chosen ? "checkmark.circle.fill" : "circle") : (chosen ? "checkmark.square.fill" : "square")
    }

    private var subtitle: String {
        var parts = [row.sizeText, row.facts.bsdName]
        if !row.volumes.isEmpty {
            parts.append(row.volumes.count == 1 ? LuskoToolWords.text("1 volume mounted") : String(format: LuskoToolWords.text("%d volumes mounted"), row.volumes.count))
        }
        return parts.joined(separator: " · ")
    }
}

// MARK: - URL source, download and clone source (shared by the page and the window)

/// The "Flash from a URL" form: address, optional login, the HTTPS hint and Download.
struct LuskoFlashURLForm: View {
    let draft: FlashURLDraft
    let allowHTTP: Bool
    var actions = LuskoFlashActions()

    var body: some View {
        let draft = self.draft
        func bind(_ key: WritableKeyPath<FlashURLDraft, String>) -> Binding<String> {
            Binding(get: { draft[keyPath: key] }, set: { var d = draft; d[keyPath: key] = $0; actions.setURL(d) })
        }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                FlashTile(symbol: "globe", size: 32)
                Text(LuskoFlashStrings.fromURLTitle).font(.system(size: 13, weight: .semibold))
                Spacer()
                Button(LuskoToolWords.text("Choose a file instead"), action: actions.closeURL).controlSize(.small)
            }
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                GridRow(alignment: .firstTextBaseline) {
                    Text(LuskoToolWords.text("Address")).font(.system(size: 12)).gridColumnAlignment(.trailing)
                    TextField(LuskoToolWords.text("Address"), text: bind(\.address), prompt: Text("https://downloads.raspberrypi.com/…/image.img.xz"))
                        .labelsHidden().textFieldStyle(.roundedBorder).autocorrectionDisabled().multilineTextAlignment(.leading)
                }
                GridRow(alignment: .firstTextBaseline) {
                    Text(LuskoToolWords.text("Username")).font(.system(size: 12))
                    HStack(spacing: 10) {
                        TextField(LuskoToolWords.text("Username"), text: bind(\.username), prompt: Text(LuskoToolWords.text("Optional")))
                            .labelsHidden().textFieldStyle(.roundedBorder).autocorrectionDisabled().multilineTextAlignment(.leading)
                        Text(LuskoToolWords.text("Password")).font(.system(size: 12))
                        SecureField(LuskoToolWords.text("Password"), text: bind(\.password), prompt: Text(LuskoToolWords.text("Optional")))
                            .labelsHidden().textFieldStyle(.roundedBorder).multilineTextAlignment(.leading)
                    }
                }
            }
            HStack(alignment: .top, spacing: 12) {
                Text(FlashURLDraft.hint(allowHTTP: allowHTTP))
                    .font(.system(size: 10.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button(LuskoFlashStrings.downloadButton, action: actions.download)
                    .buttonStyle(.luskoProminent).disabled(!draft.canDownload)
            }
        }
    }
}

/// An image being downloaded from a URL: the address (redacted), the bar, the amount and Cancel.
struct LuskoFlashDownloadingView: View {
    let address: String
    let received: UInt64
    let total: UInt64?
    var cancel: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                FlashTile(symbol: "arrow.down.circle")
                VStack(alignment: .leading, spacing: 2) {
                    Text(LuskoFlashStrings.downloading).font(.system(size: 14, weight: .semibold))
                    Text(FlashLog.redactURL(address)).font(.system(size: 11.5)).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 0)
            }
            if let fraction = FlashDownloadCopy.fraction(received: received, total: total) {
                ProgressView(value: fraction).progressViewStyle(.linear)
            } else {
                ProgressView().progressViewStyle(.linear)
            }
            Text(FlashDownloadCopy.line(received: received, total: total) + LuskoToolWords.text(" · then the image is checked before any drive is offered"))
                .font(.system(size: 11.5)).foregroundStyle(.secondary).monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
            Button(LuskoFlashStrings.cancel, action: cancel)
        }
    }
}

/// Clone, step 1: the drives that may be copied, one to choose.
struct LuskoFlashCloneSourceList: View {
    let state: FlashFlowState
    var actions = LuskoFlashActions()
    /// The window draws its own title and Back in the slot's header.
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !compact {
                HStack {
                    Text(LuskoFlashStrings.chooseSourceDrive).font(.system(size: 13, weight: .semibold))
                    Spacer()
                    if state.scanning { ProgressView().controlSize(.mini) }
                    Button(LuskoFlashStrings.refresh, action: actions.refresh).controlSize(.small)
                }
            }
            Text(LuskoFlashStrings.cloneSourceHint).font(.system(size: 11.5)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let message = state.rowsMessage {
                FlashNoticeRow(notice: FlashNotice(kind: .unsupportedDrive, severity: .blocking, title: LuskoToolWords.text("No drives offered"), detail: message))
            } else if state.sourceRows.isEmpty {
                Text(LuskoFlashStrings.noDrives).font(.system(size: 12)).foregroundStyle(.secondary).padding(.vertical, 8)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 8) {
                    ForEach(state.sourceRows) { row in
                        LuskoFlashDriveRow(row: row, mark: row.isSelectable ? .open : .blocked, radio: true,
                                           action: { actions.chooseCloneSource(row.id) })
                    }
                }
            }
            if !compact {
                Divider()
                HStack {
                    Button(LuskoToolWords.text("Back"), action: actions.changeImage)
                    Spacer()
                }
            }
        }
    }
}

// MARK: - Drop zone

struct LuskoFlashDropZone: View {
    var title = LuskoFlashStrings.dropHere
    var button = LuskoFlashStrings.chooseImage
    var caption = LuskoFlashStrings.supportedFormats
    var symbol = "externaldrive.badge.plus"
    var onDrop: (URL) -> Void
    var onChoose: () -> Void
    /// The Flash window's Image slot: the zone takes the slot's whole height.
    var fillsHeight = false
    @State private var targeted = false

    var body: some View {
        VStack(spacing: 10) {
            FlashTile(symbol: symbol, size: 44)
            Text(title).font(.system(size: 13, weight: .semibold)).multilineTextAlignment(.center)
            Button(button, action: onChoose).buttonStyle(.luskoProminent)
            Text(caption).font(.system(size: 10.5)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: fillsHeight ? .infinity : nil)
        .padding(.vertical, 22)
        .padding(.horizontal, 12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(targeted ? LuskoTheme.accentSoft : LuskoTheme.sunk))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(targeted ? LuskoTheme.accent : LuskoTheme.line,
                          style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
        .onDrop(of: [UTType.fileURL], isTargeted: $targeted) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                if let url { DispatchQueue.main.async { onDrop(url) } }
            }
            return true
        }
    }
}

// MARK: - Confirm sheet

struct LuskoFlashConfirmSheet: View {
    let state: FlashFlowState
    var actions = LuskoFlashActions()

    var body: some View {
        let rows = state.selectedRows
        let typed = FlashScreenCopy.typedPrompt(rows: rows)
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                FlashTile(symbol: "exclamationmark.triangle.fill", tint: LuskoFlashPalette.critical, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(FlashScreenCopy.confirmTitle(count: rows.count)).font(.system(size: 16, weight: .semibold))
                    Text(FlashScreenCopy.confirmBody(kind: state.kind, image: state.image?.name ?? LuskoToolWords.text("the image"),
                                                     source: state.cloneSource?.label, drives: rows.map(\.label)))
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            VStack(spacing: 8) {
                ForEach(rows) { row in driveBox(row) }
            }
            if state.expandOn {
                FlashStatusLine(tone: .ok, text: rows.count > 1
                                ? LuskoToolWords.text("After writing, the Linux partition is grown to fill each drive.")
                                : LuskoToolWords.text("After writing, the Linux partition is grown to fill the drive."))
            }
            if let typed {
                VStack(alignment: .leading, spacing: 6) {
                    (Text(LuskoToolWords.text("Type ")) + Text(typed.expected).bold() + Text(LuskoToolWords.text(" to confirm.")))
                        .font(.system(size: 12))
                    TextField(typed.expected, text: Binding(get: { state.typedText }, set: actions.setTyped))
                        .textFieldStyle(.roundedBorder)
                        .autocorrectionDisabled()
                }
            }
            Text(LuskoFlashStrings.adminNote).font(.system(size: 11)).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button(LuskoFlashStrings.back, action: actions.back).keyboardShortcut(.cancelAction)
                Button(LuskoFlashStrings.confirmErase, role: .destructive, action: actions.start)
                    .buttonStyle(.luskoProminent)
                    .tint(LuskoFlashPalette.critical)
                    .disabled(!state.canConfirm)
            }
        }
        .padding(20)
        .frame(width: 460)
    }

    private func driveBox(_ row: FlashDriveRow) -> some View {
        FlashInset {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    FlashTile(symbol: flashDriveSymbol(row.facts), size: 32)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(row.name).font(.system(size: 13, weight: .semibold))
                        Text("\(row.sizeText) · \(row.facts.bsdName)").font(.system(size: 11.5)).foregroundStyle(.secondary)
                    }
                }
                if !row.volumes.isEmpty {
                    Text(LuskoFlashStrings.mountedVolumes).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    ForEach(Array(row.volumes.enumerated()), id: \.offset) { _, volume in
                        HStack(spacing: 6) {
                            Image(systemName: "internaldrive").font(.system(size: 11)).foregroundStyle(.secondary)
                            Text(volume.name).font(.system(size: 12))
                            Text(volume.mountPoint).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                ForEach(row.warnings) { FlashNoticeRow(notice: $0) }
            }
        }
    }
}
