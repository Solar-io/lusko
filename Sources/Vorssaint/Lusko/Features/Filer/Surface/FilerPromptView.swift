// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// The Prompt page (docs/lusko/WPN-FILER-REBUILD.md §0.4). APP-ONLY. It draws `FilerPromptModel`.
//
// The prompt is the page: a large editor with Organizing and Reading tabs, what you can drop in, and how long it is. On the right, every version, what each one
// changed by word, and Restore, which makes a new version so history only grows. The fixed text around the prompt is one disclosure away, so nothing that is
// sent is hidden. Saving touches nothing but the prompt's own files: no folder run changes until the person says so.

import AppKit
import SwiftUI

struct FilerPromptView: View {
    @ObservedObject var prompt: FilerPromptModel
    @ObservedObject var service: FilerService
    @State private var stage = FilerPromptEditor.Stage.organizing
    @State private var note = ""
    @State private var frameOpen = false
    @State private var notice: String?
    @State private var confirmingRevert = false

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                header
                Divider().overlay(FilerTheme.hair)
                editor
                footer
            }
            .frame(maxWidth: .infinity)
            FilerPromptVersionsPane(prompt: prompt, service: service, stage: stage, notice: $notice)
                .frame(width: 316)
                .background(FilerTheme.pane)
                .overlay(alignment: .leading) { Rectangle().fill(FilerTheme.hair).frame(width: 1) }
        }
    }

    private var statusWords: String {
        guard let latest = prompt.latest else { return "" }
        let date = FilerPromptWords.when(latest.createdAt)
        return prompt.isDirty ? String(format: LuskoToolWords.text("Unsaved edits to version %@."), "\(latest.n)") : String(format: LuskoToolWords.text("Version %@, saved %@."), "\(latest.n)", "\(date)")
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text(FilerPage.prompt.title)
                .font(.system(size: 15, weight: .semibold))
                .accessibilityIdentifier(FilerIdentifiers.title)
            Text(statusWords)
                .font(.system(size: 12))
                .foregroundStyle(prompt.isDirty ? FilerTheme.warn : FilerTheme.t2)
                .lineLimit(1)
                .accessibilityIdentifier(FilerIdentifiers.subtitle)
            Spacer(minLength: 0)
            Button(LuskoToolWords.text("Try in Workbench")) { service.openWorkbench(organizing: prompt.organizing, reading: prompt.reading, version: prompt.isDirty ? nil : prompt.latest?.n) }
                .buttonStyle(FilerPillButtonStyle())
                .help(LuskoToolWords.text("Run this prompt on sample files. Nothing moves."))
                .accessibilityIdentifier(FilerIdentifiers.promptTry)
        }
        .padding(.leading, 14)
        .padding(.trailing, 12)
        .frame(height: 52)
    }

    private var binding: Binding<String> {
        stage == .organizing ? $prompt.organizing : $prompt.reading
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                FilerSegmented(items: FilerPromptEditor.Stage.allCases.map { .init(value: $0, label: $0.label, identifier: "\(FilerIdentifiers.promptTabs).\($0.rawValue)") }, selected: stage, label: LuskoToolWords.text("Which prompt")) { stage = $0 }
                Text(stage.note).font(.system(size: 12)).foregroundStyle(FilerTheme.t2).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            FilerPromptEditor(text: binding, stage: stage)
            frameDisclosure
        }
        .padding(.top, 12)
        .padding(.horizontal, 14)
        .padding(.bottom, 10)
    }

    /// What goes around the prompt. Shown as it is sent, with a visible stand-in for the fence's random word.
    private var frameDisclosure: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                frameOpen.toggle()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: frameOpen ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .semibold)).frame(width: 10)
                    Text(LuskoToolWords.text("What Filer adds around this prompt")).font(.system(size: 12))
                }
                .foregroundStyle(FilerTheme.t2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(frameOpen ? LuskoToolWords.sense("Open", "state") : LuskoToolWords.text("Closed"))
            .accessibilityIdentifier(FilerIdentifiers.promptFrame)
            if frameOpen {
                FilerCodeTextView(text: FilerRequestFrame.disclosure(for: stage.frame), identifier: "\(FilerIdentifiers.promptFrame).text")
                    .frame(height: 148)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(FilerTheme.ctl))
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            TextField("", text: $note, prompt: Text(prompt.latest.map { String(format: LuskoToolWords.text("Note for version %@ (optional)"), "\($0.n + 1)") } ?? LuskoToolWords.text("Note (optional)")).foregroundStyle(FilerTheme.t3))
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(FilerTheme.ctl))
                .onSubmit(save)
                .accessibilityLabel(LuskoToolWords.text("Note for this version"))
                .accessibilityIdentifier(FilerIdentifiers.promptNote)
            Button(LuskoToolWords.text("Revert")) { confirmingRevert = true }
                .buttonStyle(FilerPillButtonStyle())
                .disabled(!prompt.isDirty)
                .accessibilityIdentifier(FilerIdentifiers.promptRevert)
            Button(LuskoToolWords.text("Save Version"), action: save)
                .buttonStyle(FilerPillButtonStyle(prominent: true))
                .disabled(!prompt.isDirty)
                .keyboardShortcut("s", modifiers: .command)
                .accessibilityIdentifier(FilerIdentifiers.promptSave)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .overlay(alignment: .top) { Rectangle().fill(FilerTheme.hair).frame(height: 1) }
        .confirmationDialog(LuskoToolWords.text("Throw away your unsaved edits?"), isPresented: $confirmingRevert) {
            Button(LuskoToolWords.text("Revert"), role: .destructive) { prompt.revert() }
        } message: {
            Text(LuskoToolWords.text("The editor goes back to the latest saved version."))
        }
    }

    private func save() {
        do {
            if let made = try prompt.save(note: note.trimmingCharacters(in: .whitespacesAndNewlines)) {
                note = ""
                notice = nil
                service.promptVersionSaved(made.n)
            }
        } catch { notice = "\(error)" }
    }
}

enum FilerPromptWords {
    private static var day: DateFormatter {
        let format = DateFormatter()
        format.locale = LuskoToolWords.locale()
        format.dateStyle = .medium
        format.timeStyle = .none
        format.doesRelativeDateFormatting = true
        return format
    }
    private static var time: DateFormatter {
        let format = DateFormatter()
        format.locale = LuskoToolWords.locale()
        format.dateStyle = .none
        format.timeStyle = .short
        return format
    }

    static func when(_ seconds: Double) -> String {
        let date = Date(timeIntervalSince1970: seconds)
        return String(format: LuskoToolWords.text("%@ at %@"), "\(day.string(from: date).lowercasedFirst)", "\(time.string(from: date))")
    }
}

private extension String {
    /// "Today" reads as a word in a sentence; "Oct 12" keeps its capital.
    var lowercasedFirst: String { self == LuskoToolWords.text("Today") || self == LuskoToolWords.text("Yesterday") ? lowercased() : self }
}

// MARK: - versions

private struct FilerPromptVersionsPane: View {
    enum Against: String { case previous, editor }

    @ObservedObject var prompt: FilerPromptModel
    @ObservedObject var service: FilerService
    let stage: FilerPromptEditor.Stage
    @Binding var notice: String?
    @State private var chosen: Int?
    @State private var against = Against.previous
    @State private var confirmingRestore = false

    private var shown: FilerPromptVersion? { prompt.versions.first { $0.n == chosen } ?? prompt.versions.last }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(LuskoToolWords.text("Versions")).font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 0)
                Text("\(prompt.versions.count)").font(.system(size: 12)).monospacedDigit().foregroundStyle(FilerTheme.t3)
            }
            .padding(.horizontal, 14)
            .frame(height: 52)
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(prompt.versions.reversed(), id: \.n) { version in
                        FilerPromptVersionRow(version: version, latest: version.n == prompt.latest?.n, selected: version.n == shown?.n) { chosen = version.n }
                    }
                }
                .padding(.horizontal, 6)
                .padding(.bottom, 6)
            }
            .frame(height: min(CGFloat(prompt.versions.count) * 47 + 8, 224))
            Rectangle().fill(FilerTheme.hair).frame(height: 1)
            if let shown { changes(of: shown) }
            if let notice {
                FilerInlineNotice(text: notice, identifier: FilerIdentifiers.promptNotice).padding(.horizontal, 14).padding(.bottom, 6)
            }
            Rectangle().fill(FilerTheme.hair).frame(height: 1)
            Text(service.statusLine)
                .font(.system(size: 11))
                .foregroundStyle(FilerTheme.t3)
                .fixedSize(horizontal: false, vertical: true)   // German takes a third line; it is not cut off
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier(FilerIdentifiers.status)
        }
        .onChange(of: prompt.latest?.n) { _, _ in chosen = nil }
        .confirmationDialog(String(format: LuskoToolWords.text("Restore version %@?"), "\(shown?.n ?? 0)"), isPresented: $confirmingRestore) {
            Button(LuskoToolWords.text("Restore")) { restore() }
        } message: {
            Text(LuskoToolWords.text("Your unsaved edits go, and the old text becomes a new version. No version is lost."))
        }
    }

    private func changes(of version: FilerPromptVersion) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(String(format: LuskoToolWords.text("%@ prompt"), stage.label)).font(.system(size: 12, weight: .semibold)).foregroundStyle(FilerTheme.t2)
                Spacer(minLength: 0)
                if version.n != prompt.latest?.n {
                    Button(LuskoToolWords.text("Restore")) { if prompt.isDirty { confirmingRestore = true } else { restore() } }
                        .buttonStyle(FilerPillButtonStyle(small: true))
                        .help(LuskoToolWords.text("Makes a new version with this text."))
                        .accessibilityIdentifier(FilerIdentifiers.promptRestore)
                }
            }
            FilerSegmented(items: [.init(value: Against.previous, label: version.n == 1 ? LuskoToolWords.text("Its text") : String(format: LuskoToolWords.text("Since %@"), "\(version.n - 1)"), identifier: "filer.prompt.against.previous"),
                                   .init(value: Against.editor, label: LuskoToolWords.text("To the editor"), identifier: "filer.prompt.against.editor")],
                           selected: against, label: LuskoToolWords.text("Compare this version"), pad: 9) { against = $0 }
            ScrollView {
                Group {
                    // The first version has nothing before it, so it is its text, not a page of additions.
                    if version.n == 1, against == .previous {
                        Text(stage == .reading ? version.reading : version.organizing)
                            .font(.system(size: 12.5))
                            .filerLines(18, size: 12.5)
                            .foregroundStyle(FilerTheme.t2)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        FilerWordDiff(lines: prompt.wordDiff(version.n, reading: stage == .reading, againstEditor: against == .editor))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier(FilerIdentifiers.promptDiff)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func restore() {
        guard let n = shown?.n else { return }
        do {
            let made = try prompt.restore(n)
            notice = nil
            chosen = nil
            service.promptVersionSaved(made.n)
        } catch { notice = "\(error)" }
    }
}

private struct FilerPromptVersionRow: View {
    let version: FilerPromptVersion
    let latest: Bool
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(String(format: LuskoToolWords.text("Version %@"), "\(version.n)")).font(.system(size: 12.5, weight: .medium)).foregroundStyle(FilerTheme.t1)
                    if latest { FilerStatusTag(text: LuskoToolWords.text("LATEST"), tone: .accent) }
                    Spacer(minLength: 0)
                }
                Text(version.note.isEmpty ? FilerPromptWords.when(version.createdAt) : LuskoToolWords.shownName(version.note))
                    .font(.system(size: 12))
                    .foregroundStyle(FilerTheme.t3)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected ? FilerTheme.sel : (hovering ? FilerTheme.hov : .clear)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(FilerPromptWords.when(version.createdAt))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(FilerIdentifiers.promptVersion(version.n))
    }
}

/// Text with what changed marked in it. Removed words are struck through as well as coloured, so color is not the only thing saying it.
struct FilerWordDiff: View {
    let lines: [FilerPromptText.Line]

    private var text: AttributedString {
        var out = AttributedString()
        for line in lines {
            switch line {
            case .same(let words):
                var piece = AttributedString(words)
                piece.foregroundColor = FilerTheme.t2
                out += piece
            case .added(let words):
                var piece = AttributedString(words)
                piece.foregroundColor = FilerTheme.acct
                piece.backgroundColor = FilerTheme.sel
                out += piece
            case .removed(let words):
                var piece = AttributedString(words)
                piece.foregroundColor = FilerTheme.dngt
                piece.strikethroughStyle = .single
                out += piece
            }
        }
        return out
    }

    var body: some View {
        if lines.contains(where: { if case .same = $0 { return false }; return true }) {
            Text(text).font(.system(size: 12.5)).filerLines(18, size: 12.5).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        } else {
            Text(LuskoToolWords.text("No changes.")).font(.system(size: 12)).foregroundStyle(FilerTheme.t3)
        }
    }
}
