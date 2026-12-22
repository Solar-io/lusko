// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Inbox: a sorting desk (Lusko app windows, docs/design/apps, "Filer"; before that docs/lusko/filer-design/Main.dc.html and WPN-FILER-REBUILD.md
// Slice 4). APP-ONLY. It draws `FilerInboxModel` and decides nothing: the groups, counts and labels are the layer's, and which line a row carries is
// `FilerInboxLook`'s.
//
// What you see first is how many files wait for you and the one button that approves them. Each row reads as a move: the name it had, the name it
// will have, the folder it goes to, and a round Approve at its end. By how sure, the groups are outline tags (Sure, Fairly sure, Unsure ...) so the
// safe ones go in one click. The inspector on the right answers the question you have before approving: what is in it, and why there.
//
// Every Approve, Skip and Trash here calls the same model methods as before and is enabled exactly when the layer says so; the note saying why one is
// not stands beside the inspector's buttons, or above the footer when the inspector is closed.
//
// Rows are lazy. A section draws its peek, and Show more adds 40; even with every one of 5,000 rows uncovered only those on screen exist. A row is an
// equatable value of plain words, so ticking one box redraws one row. The list takes a new identity per mode.

import SwiftUI

private enum FilerInboxMetrics {
    static let inspectorWidth: CGFloat = 344
    static let radius: CGFloat = 12
}

struct FilerInboxView: View {
    @ObservedObject var inbox: FilerInboxModel
    @ObservedObject var service: FilerService
    /// The overlay inspector, below the column width. It starts closed (Inbox-Min.dc.html).
    @State private var inspectorOpen = false

    var body: some View {
        GeometryReader { proxy in
            let overlay = FilerWindowRules.inspectorIsOverlay(windowWidth: proxy.size.width + FilerWindowRules.sidebarWidth + 2 * FilerWindowRules.sidebarInset)
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    header(overlay: overlay)
                    if inbox.total > 0 {
                        FilerInboxList(inbox: inbox)
                    } else {
                        FilerEmptyState(page: .inbox, service: service)
                    }
                    if overlay, !inspectorOpen, inbox.total > 0 { noteBand }
                    FilerInboxFooter(inbox: inbox, service: service)
                }
                .frame(maxWidth: .infinity)
                if !overlay {
                    FilerInspector(model: inbox, service: service, overlay: false)
                        .frame(width: FilerInboxMetrics.inspectorWidth)
                        .background(FilerTheme.win)
                }
            }
            .overlay(alignment: .topTrailing) {
                if overlay, inspectorOpen {
                    FilerInspector(model: inbox, service: service, overlay: true)
                        .frame(width: FilerInboxMetrics.inspectorWidth)
                        .luskoCardBackground(radius: 14, fill: FilerTheme.win)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .padding(.top, 98)
                        .padding(.trailing, 10)
                        .padding(.bottom, 10)
                }
            }
        }
    }

    private func header(overlay: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(FilerInboxLook.headline(total: inbox.total, waiting: service.inboxWaiting))
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(FilerTheme.t1)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier(FilerIdentifiers.title)
                    if inbox.total > 0 {
                        Text(FilerInboxLook.lede(needLook: inbox.needLook))
                            .font(.system(size: 12.5))
                            .foregroundStyle(FilerTheme.t2)
                            .lineLimit(2)
                            .accessibilityLabel("\(inbox.subtitle). \(FilerInboxLook.lede(needLook: inbox.needLook))")
                            .accessibilityIdentifier(FilerIdentifiers.subtitle)
                    }
                }
                Spacer(minLength: 0)
                if inbox.total > 0 {
                    // Everything that can be approved in bulk (`sure` drives nothing now, §0.13), never Needs a look or Trash.
                    Button { inbox.approve(inbox.approvableIDs) } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark").font(.system(size: 11, weight: .bold))
                            Text(inbox.approveAllLabel)
                        }
                    }
                    .buttonStyle(FilerPillButtonStyle(prominent: true))
                    .disabled(!inbox.approveEnabled || inbox.approvableIDs.isEmpty)
                    .help(inbox.disabledNote)
                    .accessibilityIdentifier(FilerIdentifiers.inboxApproveSure)
                }
            }
            if inbox.total > 0 {
                HStack(spacing: 10) {
                    FilerCheckbox(on: inbox.allChecked, label: LuskoToolWords.text("Select all"), identifier: FilerIdentifiers.inboxSelectAll) { inbox.toggleEverything() }
                    Text(LuskoToolWords.text("Select all"))
                        .font(.system(size: 12))
                        .foregroundStyle(FilerTheme.t2)
                        .contentShape(Rectangle())
                        .onTapGesture { inbox.toggleEverything() }
                        .accessibilityHidden(true)
                    Spacer(minLength: 0)
                    FilerSegmented(items: FilerInboxMode.allCases.map { .init(value: $0, label: $0.label, identifier: FilerIdentifiers.inboxMode($0)) }, selected: inbox.mode,
                                   label: LuskoToolWords.text("Group files")) { mode in
                        FilerDevTiming.mark("mode:\(mode.rawValue)")
                        inbox.setMode(mode)
                    }
                    Button { service.recheckNow() } label: { Text(service.recheckBusy ? LuskoToolWords.text("Re-checking\u{2026}") : LuskoToolWords.text("Re-check")) }
                        .buttonStyle(FilerPillButtonStyle(small: true))
                        .disabled(service.recheckBusy || inbox.total == 0)
                        .help(LuskoToolWords.text("Ask about the files here again under today\u{2019}s rules and prompt, from what Filer already read. Names and folders you changed are left alone, and nothing moves."))
                        .accessibilityIdentifier(FilerIdentifiers.inboxRecheck)
                    if overlay {
                        Button { inspectorOpen.toggle() } label: {
                            Image(systemName: "sidebar.right")
                                .font(.system(size: 13))
                                .foregroundStyle(inspectorOpen ? FilerTheme.acct : FilerTheme.t1)
                                .frame(width: 30, height: 26)
                                .background(Capsule().fill(inspectorOpen ? FilerTheme.sel : FilerTheme.ctl))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .help(FilerStrings.showHideDetails)
                        .accessibilityLabel(FilerStrings.showHideDetails)
                        .accessibilityValue(inspectorOpen ? LuskoToolWords.sense("Open", "state") : LuskoToolWords.text("Closed"))
                        .accessibilityIdentifier(FilerIdentifiers.inboxInspectorToggle)
                    }
                }
                .padding(.leading, 10)
            }
        }
        .padding(.leading, 20)
        .padding(.trailing, 18)
        .padding(.top, 16)
        .padding(.bottom, 6)
    }

    /// With the inspector closed the disabled buttons still need their reason in plain view.
    private var noteBand: some View {
        Text(inbox.disabledNote)
            .font(.system(size: 11))
            .foregroundStyle(FilerTheme.t3)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 20)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .top) { Rectangle().fill(FilerTheme.hair).frame(height: 1) }
            .accessibilityIdentifier(FilerIdentifiers.disabledNote)
    }
}

// MARK: - the list

private struct FilerInboxList: View {
    @ObservedObject var inbox: FilerInboxModel

    var body: some View {
        let selected = inbox.current?.id
        ScrollView {
            LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                ForEach(inbox.sections) { section in
                    Section {
                        if section.isOpen {
                            VStack(spacing: 2) {
                                ForEach(section.visible) { row in
                                    FilerInboxRowView(row: row, mode: inbox.mode, selected: row.id == selected, checked: inbox.checked.contains(row.id), model: inbox)
                                        .equatable()
                                }
                            }
                            if let more = section.moreLabel {
                                Button(more) { inbox.showMore(section.id) }
                                    .buttonStyle(FilerLinkButtonStyle())
                                    .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
                                    .padding(.leading, 40)
                                    .padding(.vertical, 2)
                                    .accessibilityIdentifier(FilerIdentifiers.inboxSectionMore(section.id))
                            }
                        }
                    } header: {
                        FilerInboxSectionHeader(section: section, model: inbox, allChecked: inbox.isAllChecked(sectionID: section.id))
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 14)
        }
        // A new list per mode: nothing to diff, nothing to animate, and the top of the new grouping.
        .id(inbox.mode)
        .focusable(interactions: .edit)
        .focusEffectDisabled()
        .onMoveCommand { direction in
            if direction == .up { inbox.moveSelection(-1) }
            if direction == .down { inbox.moveSelection(1) }
        }
        .onKeyPress(.space) {
            guard let row = inbox.current, row.canCheck else { return .ignored }
            inbox.toggleChecked(row.id)
            return .handled
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(FilerIdentifiers.inboxList)
    }
}

/// A group's heading. By how sure it is the certainty as an outline tag; By folder, the folder; Needs a look and Ready for Trash are tags too.
private struct FilerInboxSectionHeader: View {
    let section: FilerInboxSection
    let model: FilerInboxModel
    let allChecked: Bool
    @State private var confirmingTrash = false

    private var tagColor: Color? {
        if let certainty = FilerInboxLook.certainty(sectionID: section.id) { return certainty.tagColor }
        if section.id == "look" { return FilerTheme.bad }
        if section.id == "trash" { return FilerTheme.t3 }
        return nil
    }

    var body: some View {
        HStack(spacing: 10) {
            if section.canApprove {
                FilerCheckbox(on: allChecked, label: String(format: LuskoToolWords.text("Select all in %@"), "\(section.leaf)"), identifier: FilerIdentifiers.inboxSectionBox(section.id)) { model.toggleAll(in: section.id) }
            } else {
                Color.clear.frame(width: 14, height: 14)
            }
            Button { model.toggleOpen(section.id) } label: {
                HStack(spacing: 8) {
                    if let tagColor {
                        FilerOutlineTag(text: section.leaf, color: tagColor)
                    } else {
                        if section.isFolder {
                            Image(systemName: "folder").font(.system(size: 12.5)).foregroundStyle(FilerTheme.t3).frame(width: 15)
                        }
                        HStack(spacing: 0) {
                            Text(section.prefix).foregroundStyle(FilerTheme.t3).truncationMode(.head)
                            Text(section.leaf).fontWeight(.semibold).foregroundStyle(FilerTheme.t1).layoutPriority(1)
                        }
                        .font(.system(size: 13))
                        .lineLimit(1)
                        .layoutPriority(1)
                        if section.destinationIsNew { FilerTag(text: LuskoToolWords.text("New folder")).layoutPriority(1) }
                    }
                    Text("\(section.countLabel) · \(section.summary)")
                        .font(.system(size: 12))
                        .foregroundStyle(FilerTheme.t2)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(FilerTheme.t3)
                        .rotationEffect(.degrees(section.isOpen ? 0 : -90))
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 30)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(section.prefix)\(section.leaf), \(section.countLabel), \(section.summary)")
            .accessibilityValue(section.isOpen ? LuskoToolWords.sense("Open", "state") : LuskoToolWords.text("Closed"))
            .accessibilityIdentifier(FilerIdentifiers.inboxSection(section.id))
            if section.canApprove {
                Button(section.approveLabel) { model.approve(section.eligibleIDs) }
                    .buttonStyle(FilerPillButtonStyle(small: true))
                    .disabled(!model.approveEnabled)
                    .help(model.disabledNote)
                    .accessibilityIdentifier(FilerIdentifiers.inboxSectionApprove(section.id))
            } else if section.id == "trash" {
                Button(String(format: LuskoToolWords.text("Move %@ to Trash\u{2026}"), "\(section.count.formatted())")) { confirmingTrash = true }
                    .buttonStyle(FilerPillButtonStyle(small: true))
                    .disabled(model.trashableIDs.isEmpty)
                    .accessibilityIdentifier(FilerIdentifiers.inboxTrashSection)
                    .confirmationDialog(String(format: LuskoToolWords.text("Move %@ to the Trash?"), "\(FilerBenchLook.plural(section.count, "file"))"), isPresented: $confirmingTrash, titleVisibility: .visible) {
                        Button(LuskoToolWords.text("Move to Trash"), role: .destructive) { model.trash(section.rowIDs) }
                        Button(LuskoToolWords.text("Cancel"), role: .cancel) {}
                    } message: {
                        Text(LuskoToolWords.text("Exactly the files listed here. They go to the Trash, not erased, and History can put them back."))
                    }
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .padding(.top, 10)
        .padding(.bottom, 4)
        .background(FilerTheme.win)
    }
}

// MARK: - a row

/// One file as a move: the name it has, the name it will have, the folder it goes to, then a round Approve.
struct FilerInboxRowView: View, Equatable {
    let row: FilerInboxRow
    let mode: FilerInboxMode
    let selected: Bool
    let checked: Bool
    let model: FilerInboxModel
    @State private var hovering = false
    @Environment(\.colorScheme) private var colorScheme

    nonisolated static func == (a: FilerInboxRowView, b: FilerInboxRowView) -> Bool {
        a.selected == b.selected && a.checked == b.checked && a.mode == b.mode && a.row == b.row
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Group {
                if row.canCheck {
                    FilerCheckbox(on: checked, label: String(format: LuskoToolWords.text("Select %@"), "\(row.file)"), identifier: FilerIdentifiers.inboxRowBox(row.id)) { model.toggleChecked(row.id) }
                } else {
                    // Needs a look and Trash are never ticked: the layer refuses, so there is no box to refuse with.
                    Color.clear.frame(width: 14, height: 14)
                }
            }
            Button { model.select(row.id) } label: { content }
                .buttonStyle(.plain)
                .accessibilityLabel(accessibilityText)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier(FilerIdentifiers.inboxRow(row.id))
            if hovering || selected, row.bucket != .trash {
                Button(LuskoToolWords.text("Skip")) { model.skip([row.id]) }
                    .buttonStyle(FilerPillButtonStyle(small: true))
                    .disabled(!model.skipEnabled)
                    .help(model.disabledNote)
                    .accessibilityLabel(String(format: LuskoToolWords.text("Skip %@"), "\(row.file)"))
            }
            approve
        }
        .padding(.leading, 10)
        .padding(.trailing, 10)
        .padding(.vertical, 9)
        .background {
            let shape = RoundedRectangle(cornerRadius: FilerInboxMetrics.radius, style: .continuous)
            if selected {
                shape.fill(FilerTheme.card)
                    .shadow(color: LuskoTheme.cardShadow.opacity(LuskoTheme.cardShadowOpacity(colorScheme) * 1.6), radius: 8, y: 3)
                    .overlay(shape.strokeBorder(FilerTheme.acc, lineWidth: 1.5))
            } else if hovering {
                shape.fill(FilerTheme.hov)
            }
        }
        .onHover { hovering = $0 }
    }

    private var accessibilityText: String {
        var words = [row.file, String(format: LuskoToolWords.text("will become %@"), "\(row.nameLabel)")]
        if !row.destination.isEmpty { words.append(String(format: LuskoToolWords.text("in %@"), "\(row.destination)")) }
        words.append(row.word)
        if row.destinationIsNew { words.append(LuskoToolWords.text("New folder")) }
        if let problem = row.problem { words.append(problem) }
        if let edit = FilerInboxLook.handEdit(row) { words.append(edit) }
        return words.joined(separator: ", ")
    }

    private var content: some View {
        HStack(alignment: .center, spacing: 11) {
            FilerFileTile(ext: row.ext)
            VStack(alignment: .leading, spacing: 1) {
                // The name it has now.
                Text(row.file)
                    .font(.system(size: 11.5))
                    .foregroundStyle(FilerTheme.t3)
                    .lineLimit(1)
                    .truncationMode(.middle)
                // The name it will have.
                HStack(spacing: 4) {
                    Text(row.nameLabel)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(row.keepsName ? FilerTheme.t2 : FilerTheme.t1)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if row.nameEdited { handMark }
                }
                if let problem = row.problem {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 9))
                        Text(problem).font(.system(size: 12)).lineLimit(2)
                    }
                    .foregroundStyle(FilerTheme.warn)
                    .padding(.top, 3)
                } else if row.bucket == .notRead, !row.why.isEmpty {
                    Text(row.why).font(.system(size: 12)).foregroundStyle(FilerTheme.t3).lineLimit(1).padding(.top, 3)
                }
                if FilerInboxLook.showsDestination(row, mode: mode) {
                    destination.padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // By how sure, the group's tag already says it.
            if mode != .certainty, row.certainty != .none {
                FilerOutlineTag(text: row.word, color: row.certainty.tagColor)
                    .opacity(hovering && !selected ? 0 : 1)
            }
        }
        .contentShape(Rectangle())
    }

    /// The folder it goes to, in a small well.
    private var destination: some View {
        HStack(spacing: 5) {
            Image(systemName: row.bucket == .trash ? "trash" : "folder").font(.system(size: 10.5)).foregroundStyle(FilerTheme.t3)
            Text(row.destination.replacingOccurrences(of: "/", with: " \u{203A} "))
                .font(.system(size: 11.5))
                .foregroundStyle(FilerTheme.t2)
                .lineLimit(1)
                .truncationMode(.head)
            if row.destinationIsNew { FilerTag(text: LuskoToolWords.text("New folder")) }
            if row.destEdited { handMark }
        }
        .padding(.leading, 6)
        .padding(.trailing, 8)
        .frame(height: 20)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(FilerTheme.ctl))
        .help(row.destination)
    }

    /// The hand-edit mark. It says what it is on hover, and to VoiceOver through the row's label.
    private var handMark: some View {
        Image(systemName: "pencil")
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(FilerTheme.acct)
            .help(FilerInboxLook.handEdit(row) ?? "")
            .accessibilityHidden(true)
    }

    /// The round button at the end of the row: approve this one file, or for Ready for Trash move this one file to the Trash (never in bulk, Slice 9).
    @ViewBuilder private var approve: some View {
        if row.bucket == .trash {
            Button { model.trash([row.id]) } label: { circle(symbol: "trash", enabled: model.canTrash(row)) }
                .buttonStyle(.plain)
                .disabled(!model.canTrash(row))
                .help(LuskoToolWords.text("Move this file to the Trash"))
                .accessibilityLabel(String(format: LuskoToolWords.text("Move %@ to the Trash"), "\(row.file)"))
                .accessibilityIdentifier(FilerIdentifiers.inboxRowTrash(row.id))
        } else {
            Button { model.approve([row.id]) } label: { circle(symbol: "checkmark", enabled: model.canApprove(row)) }
                .buttonStyle(.plain)
                .disabled(!model.canApprove(row))
                .help(model.canApprove(row) ? model.approveLabel(for: row) : model.disabledNote)
                .accessibilityLabel(String(format: LuskoToolWords.text("Approve %@"), "\(row.file)"))
        }
    }

    private func circle(symbol: String, enabled: Bool) -> some View {
        let filled = selected && enabled
        return Image(systemName: symbol)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(filled ? FilerTheme.onAcc : FilerTheme.t2)
            .frame(width: 30, height: 30)
            .background(Circle().fill(filled ? FilerTheme.acc : Color.clear))
            .overlay(Circle().strokeBorder(filled ? Color.clear : FilerTheme.line, lineWidth: 1))
            .opacity(enabled ? 1 : 0.45)
            .contentShape(Circle())
    }
}

// MARK: - footer

private struct FilerInboxFooter: View {
    @ObservedObject var inbox: FilerInboxModel
    @ObservedObject var service: FilerService

    var body: some View {
        HStack(spacing: 8) {
            if inbox.checkedCount > 0 {
                Text(inbox.selectionLabel)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(FilerTheme.t1)
                    .lineLimit(1)
                    .accessibilityIdentifier(FilerIdentifiers.inboxSelection)
                Button(LuskoToolWords.text("Clear")) { inbox.clearChecked() }
                    .buttonStyle(FilerLinkButtonStyle())
                    .accessibilityIdentifier(FilerIdentifiers.inboxClear)
                Spacer(minLength: 0)
                Button(inbox.skipCheckedLabel) { inbox.skip(Array(inbox.checked)) }
                    .buttonStyle(FilerPillButtonStyle())
                    .disabled(!inbox.skipEnabled)
                    .help(inbox.disabledNote)
                    .accessibilityIdentifier(FilerIdentifiers.inboxSkipChecked)
                Button(inbox.approveCheckedLabel) { inbox.approve(Array(inbox.checked)) }
                    .buttonStyle(FilerPillButtonStyle(prominent: true))
                    .disabled(!inbox.approveEnabled)
                    .help(inbox.disabledNote)
                    .accessibilityIdentifier(FilerIdentifiers.inboxApproveChecked)
            } else {
                Text(service.statusLine)
                    .font(.system(size: 12))
                    .foregroundStyle(FilerTheme.t3)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(FilerIdentifiers.status)
                Spacer(minLength: 8)
            }
        }
        .padding(.leading, 20)
        .padding(.trailing, 18)
        .frame(height: 44)
        .overlay(alignment: .top) { Rectangle().fill(FilerTheme.hair).frame(height: 1) }
    }
}
