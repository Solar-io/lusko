// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Inbox's inspector: the selected file, what it would become and why (docs/lusko/filer-design/Main.dc.html, the right-hand `aside`). APP-ONLY.
//
// A person can change three things here, the new name, the folder and what the file is, and none touches a file. The name and folder are hand edits to a proposal,
// which re-checks keep. "What's in it" can be corrected (Slice 8): the person's words replace Filer's, and that one file is decided again from them. "Make this a rule"
// opens the Rule Sheet on a draft built from this row, and saves nothing until the person adds it. A refused edit says why under the field it came from.

import AppKit
import SwiftUI

struct FilerInspector: View {
    @ObservedObject var model: FilerInboxModel
    @ObservedObject var service: FilerService
    /// The overlay at small window sizes leaves the picture out (Inbox-Min.dc.html).
    let overlay: Bool

    var body: some View {
        Group {
            if let row = model.current {
                // One view per file: an unsaved name belongs to the file it was typed for.
                FilerInspectorContent(row: row, model: model, service: service, overlay: overlay).id(row.id)
            } else {
                Text(FilerStrings.noFileSelected)
                    .font(.system(size: 12))
                    .foregroundStyle(FilerTheme.t3)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(LuskoToolWords.text("Selected file"))
        .accessibilityIdentifier(FilerIdentifiers.inspector)
    }
}

private struct FilerInspectorContent: View {
    let row: FilerInboxRow
    @ObservedObject var model: FilerInboxModel
    @ObservedObject var service: FilerService
    let overlay: Bool
    @State private var draft: String
    @State private var hovering = false
    @State private var choosing = false
    /// Which field the last refused edit came from, so its reason stands there.
    private enum NoticeField { case name, destination, description }
    @State private var noticeField = NoticeField.name
    /// "What's in it" while the person is correcting it, and what they have written so far.
    @State private var correcting = false
    @State private var correction = ""
    /// The rule "Make this a rule" opened the sheet on.
    @State private var ruleTarget: FilerRuleSheetTarget?
    @FocusState private var nameFocused: Bool

    init(row: FilerInboxRow, model: FilerInboxModel, service: FilerService, overlay: Bool) {
        self.row = row
        self.model = model
        self.service = service
        self.overlay = overlay
        _draft = State(initialValue: FilerInboxLook.shownName(row))
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if !overlay { FilerFilePicture(path: row.path, ext: row.ext, height: 196) }
                    nameBlock
                    descriptionBlock
                    destinationBlock
                    whyBlock
                }
                .padding(.top, 4)
                .padding(.bottom, 12)
                .padding(.leading, 6)
                .padding(.trailing, 20)
            }
            footer
        }
        // A reason belongs to the file it was given for, so it does not follow the selection to the next one.
        .onDisappear { model.clearNotice() }
        .sheet(item: $ruleTarget) { target in
            if let rules = service.rules { FilerRuleSheet(target: target, rules: rules, service: service) }
        }
    }

    // MARK: name

    private var nameBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            // Wraps: a one-line field cuts a long name at the edge of the panel with nothing to say so.
            TextField("", text: $draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 15, weight: .semibold))
                .lineLimit(1...3)
                .focused($nameFocused)
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
                .frame(minHeight: 24)
                .background {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(nameFocused ? FilerTheme.card : .clear)
                        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(nameFocused ? FilerTheme.acc : (hovering ? FilerTheme.line : .clear), lineWidth: 1))
                        .shadow(color: nameFocused ? FilerTheme.sel : .clear, radius: 0)
                }
                .padding(.horizontal, -4)
                .padding(.top, -3)
                .onHover { hovering = $0 }
                .onSubmit { commitName(); if model.notice == nil { nameFocused = false } }
                .onChange(of: nameFocused) { _, focused in if !focused { commitName() } }
                .onChange(of: FilerInboxLook.shownName(row)) { _, shown in if !nameFocused { draft = shown } }
                .onExitCommand { draft = FilerInboxLook.shownName(row); nameFocused = false; model.clearNotice() }
                .accessibilityLabel(LuskoToolWords.text("New name"))
                .accessibilityIdentifier(FilerIdentifiers.inspectorName)
            VStack(alignment: .leading, spacing: 0) {
                Text(FilerInboxLook.wasLine(row))
                    .font(.system(size: 12))
                    .filerLines(16, size: 12)
                    .foregroundStyle(FilerTheme.t2)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .accessibilityIdentifier(FilerIdentifiers.inspectorWas)
                Text(FilerInboxLook.originLine(row))
                    .font(.system(size: 12))
                    .filerLines(16, size: 12)
                    .foregroundStyle(FilerTheme.t3)
                    .lineLimit(1)
            }
            if let edited = FilerInboxLook.handEdit(row) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Image(systemName: "pencil").font(.system(size: 9, weight: .semibold)).foregroundStyle(FilerTheme.acct)
                    Text(edited).font(.system(size: 12)).foregroundStyle(FilerTheme.t2).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 2)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier(FilerIdentifiers.inspectorEdited)
            }
            if noticeField == .name, let notice = model.notice {
                FilerInlineNotice(text: notice, identifier: FilerIdentifiers.inspectorNotice).padding(.top, 3)
            }
        }
    }

    private func commitName() {
        let typed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        // Only a real change is a hand edit: a re-check would otherwise be locked out of a row nobody touched.
        guard typed != FilerInboxLook.shownName(row) else { return }
        noticeField = .name
        model.rename(row.id, to: typed)
    }

    // MARK: what is in it

    private var descriptionBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                FilerInspectorLabel(LuskoToolWords.text("What’s in it"))
                Spacer(minLength: 0)
                if !correcting, !row.onlyName || !row.description.isEmpty {
                    Button(LuskoToolWords.text("Correct")) { correction = row.description; noticeField = .description; model.clearNotice(); correcting = true }
                        .buttonStyle(FilerLinkButtonStyle())
                        .help(LuskoToolWords.text("Say what this file is in your own words. Filer decides this file again from them."))
                        .accessibilityIdentifier(FilerIdentifiers.inspectorCorrect)
                }
            }
            if correcting { correctionEditor } else { descriptionText }
            if noticeField == .description, let notice = model.notice {
                FilerInlineNotice(text: notice, identifier: FilerIdentifiers.inspectorNotice).padding(.top, 2)
            }
        }
    }

    private var correctionEditor: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextEditor(text: $correction)
                .font(.system(size: 12.5))
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 4)
                .padding(.vertical, 5)
                .frame(minHeight: 96)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(FilerTheme.card))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(FilerTheme.acc, lineWidth: 1))
                .accessibilityLabel(LuskoToolWords.text("What this file is"))
                .accessibilityIdentifier(FilerIdentifiers.inspectorCorrectText)
            HStack(spacing: 8) {
                Text(LuskoToolWords.text("Decides this file again. Nothing moves.")).font(.system(size: 11)).foregroundStyle(FilerTheme.t3)
                Spacer(minLength: 0)
                Button(LuskoToolWords.text("Cancel")) { correcting = false; model.clearNotice() }
                    .buttonStyle(FilerPillButtonStyle(small: true))
                    .accessibilityIdentifier(FilerIdentifiers.inspectorCorrectCancel)
                Button(LuskoToolWords.text("Save")) { if model.correctDescription(row.id, to: correction) { correcting = false } }
                    .buttonStyle(FilerPillButtonStyle(prominent: true, small: true))
                    .disabled(correction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier(FilerIdentifiers.inspectorCorrectSave)
            }
        }
    }

    private var descriptionText: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(FilerInboxLook.contents(row))
                .font(.system(size: 13))
                .lineSpacing(3)
                .foregroundStyle(row.description.isEmpty ? FilerTheme.t2 : FilerTheme.t1)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .accessibilityIdentifier(FilerIdentifiers.inspectorDescription)
            if row.descriptionIsCorrected {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Image(systemName: "pencil").font(.system(size: 9, weight: .semibold)).foregroundStyle(FilerTheme.acct)
                    Text(LuskoToolWords.text("Your words")).font(.system(size: 12)).foregroundStyle(FilerTheme.t2)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    // MARK: where it goes

    private var destinationBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            FilerInspectorLabel(LuskoToolWords.text("Move to"))
            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: row.bucket == .trash ? "trash" : "folder").font(.system(size: 11)).frame(width: 13)
                    Text(row.destination.isEmpty ? FilerStrings.nothingProposed : row.destination)
                        .font(.system(size: 12))
                        .foregroundStyle(row.destination.isEmpty ? FilerTheme.t3 : FilerTheme.t1)
                        .lineLimit(1)
                        .truncationMode(.head)
                    Spacer(minLength: 0)
                    if row.destinationIsNew { FilerTag(text: LuskoToolWords.text("New folder")) }
                    if row.destEdited {
                        Image(systemName: "pencil").font(.system(size: 9, weight: .semibold)).foregroundStyle(FilerTheme.acct).accessibilityHidden(true)
                    }
                }
                .padding(.horizontal, 9)
                .frame(height: 28)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(FilerTheme.ctl))
                .help(row.destination)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(String(format: LuskoToolWords.text("Move to %@%@"), "\(row.destination.isEmpty ? FilerStrings.nothingProposed : row.destination)", row.destinationIsNew ? LuskoToolWords.text(", New folder") : ""))
                .accessibilityIdentifier(FilerIdentifiers.inspectorDestination)
                Button(LuskoToolWords.text("Change")) { choosing = true }
                    .buttonStyle(FilerPillButtonStyle(small: true))
                    .disabled(row.bucket == .trash)
                    .accessibilityIdentifier(FilerIdentifiers.inspectorChange)
                    .popover(isPresented: $choosing, arrowEdge: .leading) {
                        FilerDestinationPicker(row: row, model: model, service: service) { path in
                            noticeField = .destination
                            choosing = false
                            model.changeDestination(row.id, to: path)
                        }
                    }
            }
            if noticeField == .destination, let notice = model.notice {
                FilerInlineNotice(text: notice, identifier: FilerIdentifiers.inspectorNotice).padding(.top, 2)
            }
        }
    }

    // MARK: why

    private var whyBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                FilerInspectorLabel(LuskoToolWords.text("Why here"))
                Spacer(minLength: 0)
                if row.certainty != .none { FilerOutlineTag(text: row.word, color: row.certainty.tagColor) }
            }
            if let problem = row.problem {
                FilerInlineNotice(text: problem, identifier: FilerIdentifiers.inspectorProblem).padding(.bottom, 2)
            }
            if !row.why.isEmpty {
                Text(row.why)
                    .font(.system(size: 13))
                    .lineSpacing(3)
                    .foregroundStyle(FilerTheme.t1)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(FilerIdentifiers.inspectorWhy)
            }
            if !row.rule.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Image(systemName: "doc.plaintext").font(.system(size: 10)).frame(width: 12)
                    Text(row.rule).font(.system(size: 12)).filerLines(16, size: 12).fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(FilerTheme.t3)
                .padding(.top, 2)
            }
            let draft = model.ruleDraft(for: row.id)
            Button(LuskoToolWords.text("Make this a rule\u{2026}")) { if let draft { ruleTarget = .draft(draft) } }
                .buttonStyle(FilerLinkButtonStyle())
                .disabled(draft == nil || service.rules == nil)
                .help(draft == nil ? FilerRuleDraft.noFolderWords : LuskoToolWords.text("Opens a new rule about files like this one, filed here. Nothing is saved until you add it."))
                .padding(.top, 2)
                .accessibilityIdentifier(FilerIdentifiers.inspectorMakeRule)
        }
    }

    // MARK: Skip and Approve

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if row.bucket == .trash {
                    Button(LuskoToolWords.text("Move to Trash")) { model.trash([row.id]) }
                        .buttonStyle(FilerPillButtonStyle(prominent: true))
                        .disabled(!model.canTrash(row))
                        .accessibilityIdentifier(FilerIdentifiers.inspectorTrash)
                } else {
                    Button(model.approveLabel(for: row)) { model.approve([row.id]) }
                        .buttonStyle(FilerPillButtonStyle(prominent: true))
                        .disabled(!model.canApprove(row))
                        .keyboardShortcut(.return, modifiers: .command)
                        .accessibilityIdentifier(FilerIdentifiers.inspectorApprove)
                }
                Button(LuskoToolWords.text("Skip")) { model.skip([row.id]) }
                    .buttonStyle(FilerPillButtonStyle())
                    .disabled(!model.skipEnabled)
                    .keyboardShortcut(.delete, modifiers: .command)
                    .accessibilityIdentifier(FilerIdentifiers.inspectorSkip)
                Spacer(minLength: 0)
            }
            if row.bucket == .trash {
                Text(FilerFinderTrash.footer(FilerFinderTrash.emptiesItself()))
                    .font(.system(size: 11))
                    .lineSpacing(1.5)
                    .foregroundStyle(FilerTheme.t3)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(FilerIdentifiers.trashFooter)
            }
            Text(model.disabledNote)
                .font(.system(size: 11))
                .lineSpacing(1.5)
                .foregroundStyle(FilerTheme.t3)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(FilerIdentifiers.disabledNote)
        }
        .padding(.top, 10)
        .padding(.bottom, 16)
        .padding(.leading, 6)
        .padding(.trailing, 20)
    }
}

struct FilerInspectorLabel: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text.uppercased()).font(.system(size: 11, weight: .semibold)).tracking(0.5).filerLines(15, size: 11).foregroundStyle(FilerTheme.t3)
            .accessibilityLabel(text)
    }
}

// MARK: - the picture

/// The file itself, from QuickLook, where the board draws a stand-in: paper near the top of the well, a wide picture in the middle of it. A file that has
/// no thumbnail, or that lives only in iCloud (asking would download it, decision 10), shows its type in a tile.
struct FilerFilePicture: View {
    let path: String
    let ext: String
    var height: CGFloat = 158
    @State private var image: NSImage?

    private static let side: CGFloat = 240

    var body: some View {
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(FilerTheme.side)
            if let image, let size = pixelSize(image) {
                let aspect = size.width / max(size.height, 1)
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(aspect, contentMode: .fit)
                    .frame(width: aspect > 1 ? 260 : 150)
                    .shadow(color: LuskoTheme.cardShadow.opacity(0.25), radius: 3, y: 1)
                    .padding(.top, aspect > 1 ? max(10, (height - 260 / aspect) / 2) : 14)
            } else {
                Text(ext.isEmpty ? "FILE" : String(ext.prefix(5)))
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(FilerTheme.t2)
                    .frame(width: 64, height: 64)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(FilerTheme.card))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(FilerTheme.line, lineWidth: 1))
                    .frame(maxHeight: .infinity)
            }
        }
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .luskoCardBackground(radius: 10, fill: .clear)
        .accessibilityHidden(true)
        .task(id: path) {
            image = nil
            guard !path.isEmpty, !FilerDataless.isDataless(path: path) else { return }
            image = LuskoOrganizerThumbnails.shared.cached(path, side: Self.side)
            if image == nil { image = await LuskoOrganizerThumbnails.shared.image(for: path, side: Self.side) }
        }
    }

    /// The picture's real shape. The thumbnail cache hands back a square `NSImage` whatever the pixels are, so the size comes from the pixels.
    private func pixelSize(_ image: NSImage) -> CGSize? {
        guard let bitmap = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return CGSize(width: bitmap.width, height: bitmap.height)
    }
}

// MARK: - Change

/// The "Change" popover (plan §8.1 item 7): the folders Filer knows, and Choose… for any other.
private struct FilerDestinationPicker: View {
    let row: FilerInboxRow
    let model: FilerInboxModel
    let service: FilerService
    let pick: (String) -> Void
    @State private var choices: [FilerDestination] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(LuskoToolWords.text("Move to"))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(FilerTheme.t3)
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 4)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(choices) { choice in
                        FilerDestinationChoice(choice: choice) { pick(choice.path) }
                    }
                }
                .padding(.horizontal, 4)
            }
            // A scroll view in a popover has no height of its own: this is the list's, up to ten rows.
            .frame(height: min(CGFloat(choices.count) * 26, 260))
            Rectangle().fill(FilerTheme.hair).frame(height: 1).padding(.top, 4)
            Button(FilerStrings.chooseEllipsis) {
                FilerFolderPanel.choose(message: FilerStrings.chooseDestinationMessage, service: service) { pick($0) }
            }
            .buttonStyle(FilerLinkButtonStyle())
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .accessibilityIdentifier(FilerIdentifiers.inspectorChoose)
        }
        .frame(width: 280)
        .background(FilerTheme.pane)
        .onAppear { choices = model.destinationChoices() }
    }
}

private struct FilerDestinationChoice: View {
    let choice: FilerDestination
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "folder").font(.system(size: 11)).foregroundStyle(FilerTheme.t2).frame(width: 13)
                Text(choice.label).font(.system(size: 12.5)).foregroundStyle(FilerTheme.t1).lineLimit(1).truncationMode(.head)
                Spacer(minLength: 0)
                if !choice.exists { FilerTag(text: LuskoToolWords.text("New folder")) }
            }
            .padding(.leading, 8 + CGFloat(choice.depth) * 12)
            .padding(.trailing, 8)
            .frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(hovering ? FilerTheme.hov : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(choice.label)
        .accessibilityIdentifier("filer.inspector.choice.\(choice.key)")
    }
}
