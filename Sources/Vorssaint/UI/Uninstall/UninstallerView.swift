// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

/// The uninstaller: pick an app from the grid or drop one, tick which of its files go, look once more, then move them
/// to the Trash. LUSKO: one view for its own window, Settings and Cleaner's Uninstall, drawn with Cleaner's parts; what
/// is found and removed is `AppUninstaller`'s work, as before.
struct UninstallerView: View {
    enum Place {
        /// Its own window or Settings: this view brings the words, the ground and its options.
        case window
        /// Inside Cleaner, which has all of that. `openTrash` goes to Cleaner's own Trash.
        case cleaner(openTrash: () -> Void)
    }

    var place = Place.window
    @ObservedObject private var l10n = L10n.shared

    var body: some View {
        switch place {
        case let .cleaner(openTrash): UninstallerFlow(options: false, openTrash: openTrash)
        case .window:
            GeometryReader { space in
                UninstallerFlow(options: true, openTrash: LuskoCleanerFinder.openTrash)
                    .environment(\.cleanerText, LuskoCleanerText(l10n.language, locale: l10n.language.formattingLocale()))
                    .environment(\.cleanerNarrow, space.size.width < 700)
            }
            .background(LuskoTheme.window)
            .foregroundStyle(LuskoTheme.ink)
        }
    }
}

private struct UninstallerFlow: View {
    /// The Uninstaller's two switches, which Cleaner keeps on its own Options screen.
    let options: Bool
    let openTrash: () -> Void
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var uninstaller = AppUninstaller.shared
    @ObservedObject private var homebrew = HomebrewManager.shared
    @ObservedObject private var permissions = Permissions.shared
    @ObservedObject private var library = LuskoAppLibrary.shared
    @Environment(\.cleanerText) private var text
    @Environment(\.cleanerNarrow) private var narrow
    @State private var dropTargeted = false
    @State private var search = ""
    @State private var sort = LuskoAppSort.opened
    /// The last look, after the list of files.
    @State private var reviewing = false
    @State private var showsOptions = false
    @State private var pendingHomebrewRemoval: AppUninstaller.HomebrewRemovalConfirmation?
    @State private var showHomebrewDetails = false

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onAppear {
                uninstaller.clearRefusal()
                library.refresh { UninstallerSupport.offeredApplications() }
            }
            .onDisappear { uninstaller.clearRefusal() }
            .onChange(of: uninstaller.phase) { _, phase in
                reviewing = false
                if phase == .empty { library.refresh { UninstallerSupport.offeredApplications() } }
            }
            .alert(l10n.s.homebrewConfirmUninstallTitle,
                   isPresented: Binding(get: { pendingHomebrewRemoval != nil },
                                        set: { if !$0 { pendingHomebrewRemoval = nil } }),
                   presenting: pendingHomebrewRemoval) { confirmation in
                Button(l10n.s.uninstallerCancel, role: .cancel) {}
                Button(l10n.s.homebrewUninstall, role: .destructive) {
                    pendingHomebrewRemoval = nil
                    uninstaller.removeSelectedWithHomebrew(confirmation: confirmation)
                }
            } message: { confirmation in
                Text(String(format: l10n.s.homebrewConfirmUninstallBodyFormat, confirmation.package.displayName))
            }
    }

    @ViewBuilder
    private var content: some View {
        switch uninstaller.phase {
        case .empty: picking
        case .scanning: busy(l10n.s.uninstallerScanning)
        case .results: if reviewing { review } else { files }
        case .removing: busy(l10n.s.uninstallerRemoving)
        case let .done(freed, failed): done(freed: freed, failed: failed)
        }
    }

    private var title: some View {
        HStack(spacing: 0) {
            LuskoCleanerTitle(name: text.s.uninstall, symbol: "xmark.square")
            Spacer(minLength: 0)
        }
        .overlay(alignment: .trailing) {
            if options {
                LuskoCleanerRound(symbol: "slider.horizontal.3", label: text.a.seeOptions, selected: showsOptions) { showsOptions = true }
                    .popover(isPresented: $showsOptions, arrowEdge: .bottom) { UninstallerOptions() }
                    // The page leaves this corner free for it.
                    .offset(x: 44)
            }
        }
    }

    // MARK: Picking an app

    private var picking: some View {
        LuskoCleanerPage {
            title
        } top: {
            LuskoAppGridTop(library: library)
        } tools: {
            LuskoAppSearch(search: $search, prompt: l10n.s.uninstallerPickerSearch)
        } content: {
            LuskoCleanerScroll {
                dropPlace
                if let refusal = uninstaller.refusal {
                    UninstallRefusalNote(refusal: refusal)
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(LuskoCleanerInk.warnSoft))
                }
                if !permissions.fullDiskAccess { access }
                LuskoAppGrid(library: library, sort: $sort, search: search, emptyNote: l10n.s.uninstallerPickerHiddenNote,
                             noneFound: l10n.s.uninstallerPickerEmpty) { uninstaller.select(appURL: $0) }
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let app = urls.first(where: { $0.pathExtension == "app" }) ?? urls.first else { return false }
            return uninstaller.select(appURL: app)
        } isTargeted: { dropTargeted = $0 }
    }

    private var access: some View {
        LuskoCleanerNote(symbol: "info.circle", sentence: l10n.s.uninstallerFDANote) {
            HStack(spacing: 8) {
                LuskoCleanerButton(l10n.s.uninstallerFDAGrant, size: .small) { permissions.requestFullDiskAccess() }
                // Access counts only after a relaunch.
                LuskoCleanerButton(l10n.s.uninstallerFDARelaunch, size: .small) { appDelegate()?.relaunchApp() }
            }
            .fixedSize()
        }
        .help(l10n.s.uninstallerFDAHint)
    }

    private var dropPlace: some View {
        HStack(spacing: 16) {
            LuskoCleanerIcon(name: "square.and.arrow.down", size: 22)
                .foregroundStyle(dropTargeted ? LuskoTheme.accentInk : LuskoTheme.muted)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: l10n.s.uninstallerDropTitle).font(.system(size: 15, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
                Text(verbatim: text.a.pickBelow).font(.system(size: 13)).foregroundStyle(LuskoTheme.muted)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 22).padding(.vertical, 14)
        .background(RoundedRectangle(cornerRadius: LuskoTheme.cardRadius, style: .continuous)
            .fill(dropTargeted ? LuskoTheme.accentSoft : .clear))
        .overlay(RoundedRectangle(cornerRadius: LuskoTheme.cardRadius, style: .continuous)
            .strokeBorder(dropTargeted ? LuskoTheme.accent : LuskoTheme.line, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
        .animation(.easeOut(duration: 0.15), value: dropTargeted)
        .accessibilityElement(children: .combine)
    }

    // MARK: Busy

    private func busy(_ message: String) -> some View {
        LuskoCleanerPage {
            title
        } top: {
            EmptyView()
        } content: {
            VStack(spacing: 14) {
                if let target = uninstaller.target {
                    Image(nsImage: target.icon).resizable().interpolation(.high).frame(width: 72, height: 72)
                    Text(verbatim: target.name).font(.system(size: 20, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
                }
                HStack(spacing: 10) {
                    LuskoCleanerSpinner(side: 16)
                    Text(verbatim: message).font(.system(size: 14)).foregroundStyle(LuskoTheme.ink2)
                }
                if uninstaller.phase == .scanning {
                    LuskoCleanerButton(l10n.s.uninstallerCancel, size: .small) { uninstaller.reset() }.padding(.top, 6)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.bottom, 60)
        }
    }

    // MARK: Its files

    private var ticked: [AppUninstaller.Leftover] { uninstaller.items.filter(\.include) }

    private var sections: [UninstallerPart] {
        AppUninstaller.Category.allCases.compactMap { category in
            let items = uninstaller.items.filter { $0.category == category }.sorted { $0.size > $1.size }
            return items.isEmpty ? nil : UninstallerPart(category: category, items: items)
        }
    }

    private func header(_ name: String, _ detail: String, bytes: Int64) -> some View {
        HStack(alignment: .center, spacing: 16) {
            if let icon = uninstaller.target?.icon {
                Image(nsImage: icon).resizable().interpolation(.high).frame(width: 60, height: 60).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: name).font(.system(size: 26, weight: .semibold)).tracking(-0.45).foregroundStyle(LuskoTheme.ink)
                    .lineLimit(2).minimumScaleFactor(0.8).cleanerHeading()
                Text(verbatim: detail).font(.system(size: 14)).foregroundStyle(LuskoTheme.ink2).monospacedDigit()
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 12)
            LuskoCleanerBigSize(bytes: bytes, size: narrow ? 42 : 54).fixedSize()
        }
        .padding(.top, 8)
    }

    private var files: some View {
        let sections = sections
        let chosen = ticked
        return LuskoCleanerPage {
            title
        } top: {
            header(uninstaller.target?.name ?? "", uninstaller.target.map { $0.bundleID ?? $0.url.path } ?? "",
                   bytes: uninstaller.totalSize)
        } content: {
            LuskoCleanerScroll {
                UninstallerBar(parts: sections)
                homebrewStatus
                ForEach(sections) { part in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 9) {
                            RoundedRectangle(cornerRadius: 3, style: .continuous).fill(part.shade).frame(width: 12, height: 12)
                            Text(verbatim: label(for: part.category)).font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(LuskoTheme.ink).cleanerHeading()
                            Text(verbatim: text.size(part.bytes)).font(.system(size: 13)).foregroundStyle(LuskoTheme.muted).monospacedDigit()
                        }
                        .padding(.horizontal, 2)
                        LuskoCleanerRows(data: part.items) { row($0) }
                    }
                }
            }
            .disabled(uninstaller.isRemovingWithHomebrew)
        } bar: {
            LuskoCleanerSentence(chosen.isEmpty ? text.s.nothingTicked
                : text.fill(text.s.ticked, text.count(\.nItems, chosen.count), text.size(uninstaller.selectedSize)))
                .font(.system(size: 14)).foregroundStyle(LuskoTheme.ink2).monospacedDigit()
                .frame(maxWidth: .infinity, alignment: .leading)
            LuskoCleanerButton(text.a.chooseAnother) { uninstaller.reset() }.disabled(uninstaller.isRemovingWithHomebrew)
            LuskoCleanerButton(chosen.isEmpty ? text.s.review : text.fill(text.s.reviewSize, text.size(uninstaller.selectedSize)),
                               kind: .primary) { reviewing = true }
                .disabled(chosen.isEmpty || uninstaller.isRemovingWithHomebrew)
        }
    }

    private func row(_ item: AppUninstaller.Leftover) -> some View {
        LuskoCleanerRow(title: item.name, detail: LuskoCleanerFinder.short(item.url.deletingLastPathComponent().path),
                        bytes: item.size, on: item.include, path: item.url.path,
                        spoken: item.confidence == .related ? text.s.tagLook : "") {
            uninstaller.setInclude($0, for: item.id)
        } lead: {
            EmptyView()
        } extra: {
            if item.confidence == .related {
                LuskoCleanerTag(title: text.s.tagLook, tone: .warn, help: l10n.s.cleanerOptionalSection)
            }
        }
    }

    // MARK: The last look

    private var review: some View {
        let going = ticked
        let name = uninstaller.target?.name ?? ""
        return LuskoCleanerPage {
            Button { reviewing = false } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold))
                    Text(verbatim: name).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                }
                .foregroundStyle(LuskoTheme.accentInk).frame(minHeight: 26).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .cleanerFocusRing(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .disabled(uninstaller.isRemovingWithHomebrew)
            .accessibilityLabel("\(text.s.back), \(name)")
        } top: {
            header(text.fill(text.a.removeQuestion, name), text.counted(text.a.itemsGo, going.count), bytes: uninstaller.selectedSize)
        } content: {
            LuskoCleanerScroll {
                homebrewStatus
                if uninstaller.selectedHomebrewPackage == nil {
                    LuskoCleanerNote(symbol: "trash", sentence: text.a.trashNote)
                }
                LuskoCleanerRows(data: going) { item in
                    HStack(spacing: 13) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: item.name).font(.system(size: 14, weight: .medium)).foregroundStyle(LuskoTheme.ink)
                                .lineLimit(1).truncationMode(.middle)
                            Text(verbatim: LuskoCleanerFinder.short(item.url.deletingLastPathComponent().path))
                                .font(.system(size: 12.5)).foregroundStyle(LuskoTheme.muted).lineLimit(1).truncationMode(.middle)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Text(verbatim: text.size(item.size)).font(.system(size: 14, weight: .medium)).monospacedDigit()
                            .foregroundStyle(LuskoTheme.ink)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 8).frame(minHeight: 56)
                    .accessibilityElement(children: .combine)
                }
            }
        } bar: {
            Spacer(minLength: 0)
            LuskoCleanerButton(text.s.back) { reviewing = false }.disabled(uninstaller.isRemovingWithHomebrew)
            LuskoCleanerButton(text.fill(text.a.uninstallNamed, name), kind: .primary) {
                if let confirmation = uninstaller.homebrewRemovalConfirmation {
                    pendingHomebrewRemoval = confirmation
                } else {
                    uninstaller.removeSelected()
                }
            }
            .disabled(going.isEmpty || uninstaller.isRemovingWithHomebrew
                      || (uninstaller.selectedHomebrewPackage != nil && homebrew.isBusy))
        }
    }

    @ViewBuilder
    private var homebrewStatus: some View {
        if let package = uninstaller.selectedHomebrewPackage {
            if let status = homebrew.operationStatus,
               status.action == .uninstall,
               status.package?.id == package.id {
                VStack(alignment: .leading, spacing: 12) {
                    HomebrewOperationStatusView(status: status,
                                                log: homebrew.log,
                                                terminalFallbackCommand: homebrew.terminalFallbackCommand,
                                                compact: false,
                                                showDetails: $showHomebrewDetails,
                                                onCancel: homebrew.cancelOperation,
                                                onClear: homebrew.clearLog,
                                                onOpenTerminal: homebrew.openTerminalFallback)
                    if let tap = homebrew.untrustedTap { HomebrewTrustCard(tap: tap) }
                    if let error = homebrew.errorMessage, !error.isEmpty {
                        LuskoCleanerNote(symbol: "exclamationmark.triangle", sentence: error, tone: .warn)
                    }
                }
            } else {
                LuskoCleanerNote(symbol: "shippingbox",
                                 sentence: String(format: l10n.s.uninstallerHomebrewPackageFormat, package.displayName))
            }
        }
    }

    // MARK: Done

    private func done(freed: Int64, failed: [AppUninstaller.Leftover]) -> some View {
        LuskoCleanerPage {
            title
        } top: {
            EmptyView()
        } content: {
            LuskoCleanerScroll(spacing: 20) {
                HStack(alignment: .center, spacing: 20) {
                    LuskoCleanerSeal(symbol: failed.isEmpty ? "checkmark" : "exclamationmark", tone: failed.isEmpty ? .ok : .warn)
                    VStack(alignment: .leading, spacing: 0) {
                        LuskoCleanerBigSize(bytes: freed)
                        if failed.isEmpty { LuskoCleanerPara(text.fill(text.a.doneLine, uninstaller.target?.name ?? ""), lead: true) }
                    }
                }
                if !failed.isEmpty {
                    UninstallFailureNote(items: failed)
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(LuskoCleanerInk.warnSoft))
                }
                HStack(spacing: 10) {
                    LuskoCleanerButton(l10n.s.uninstallerAnother, kind: .primary) { uninstaller.reset() }
                    LuskoCleanerButton(text.a.openTrash, symbol: "trash", action: openTrash)
                }
            }
        }
    }

    // MARK: Words

    private func label(for category: AppUninstaller.Category) -> String {
        switch category {
        case .app: return l10n.s.uninstallerCatApp
        case .support: return l10n.s.uninstallerCatSupport
        case .caches: return l10n.s.uninstallerCatCaches
        case .preferences: return l10n.s.uninstallerCatPreferences
        case .containers: return l10n.s.uninstallerCatContainers
        case .logs: return l10n.s.uninstallerCatLogs
        case .state: return l10n.s.uninstallerCatState
        case .other: return l10n.s.uninstallerCatOther
        }
    }
}

// MARK: - Parts

private struct UninstallerPart: Identifiable {
    let category: AppUninstaller.Category
    let items: [AppUninstaller.Leftover]
    var id: Int { category.rawValue }
    var bytes: Int64 { items.reduce(0) { $0 + $1.size } }

    var shade: Color {
        switch category {
        case .app: return LuskoTheme.ink2
        case .containers: return LuskoTheme.seriesAmber
        case .support: return LuskoTheme.seriesTeal
        case .caches: return LuskoTheme.seriesBlue
        case .logs: return LuskoTheme.seriesCoral
        case .preferences: return LuskoCleanerInk.used
        case .state: return LuskoTheme.muted
        case .other: return LuskoTheme.line
        }
    }
}

/// What the app's space is made of. The headings below are its key.
private struct UninstallerBar: View {
    let parts: [UninstallerPart]

    var body: some View {
        let shown = parts.filter { $0.bytes > 0 }
        GeometryReader { space in
            let widths = LuskoCleanerMeter.widths(shown.map(\.bytes), in: space.size.width - 2 * CGFloat(max(0, shown.count - 1)))
            HStack(spacing: 2) {
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, part in
                    Rectangle().fill(part.shade).frame(width: widths[index])
                }
            }
        }
        .frame(height: 26)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// The Uninstaller's own two switches.
private struct UninstallerOptions: View {
    @ObservedObject private var l10n = L10n.shared
    @AppStorage(DefaultsKey.uninstallerCommandBarEnabled) private var commandBarEnabled = false
    @AppStorage(DefaultsKey.uninstallerWatchesTrash) private var watchesTrash = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            option(l10n.s.uninstallerCommandBarToggle, l10n.s.uninstallerCommandBarCaption, commandBarEnabled) { commandBarEnabled = $0 }
            option(l10n.s.uninstallerWatchTrashToggle, l10n.s.uninstallerWatchTrashCaption, watchesTrash) {
                watchesTrash = $0
                TrashAppWatcher.shared.syncWithPreferences()
            }
        }
        .padding(18)
        .frame(width: 380)
    }

    private func option(_ title: String, _ detail: String, _ on: Bool, change: @escaping (Bool) -> Void) -> some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title).font(.system(size: 14, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                LuskoCleanerFine(detail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            LuskoCleanerSwitch(on: on, label: title, toggle: change)
        }
    }
}
