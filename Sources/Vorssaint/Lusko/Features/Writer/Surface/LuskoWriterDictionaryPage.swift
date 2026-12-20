// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-8 (docs/lusko/WPW-WRITER.md §8). The Strike window's Dictionary page: words Strike never changes, the person's own "always
// fix these" pairs, the words Strike stopped fixing after three undos, and the one switch for the built-in table of common typos. Every
// edit goes through `LuskoWriterDictionaryStore` (validated, written to disk before the row appears). The page links to Text Snippets for
// expansions instead of duplicating them: Strike fixes mistakes, snippets grow short codes into text.

import AppKit
import SwiftUI

struct LuskoWriterDictionaryPage: View {
    private enum Tab: Hashable { case words, forced, undone }

    @ObservedObject private var service = LuskoWriterService.shared
    @State private var tab = Tab.words
    @State private var newWord = ""
    @State private var fromWord = ""
    @State private var toWord = ""
    @State private var notice: String?
    @State private var lookupWord = ""

    private var dictionary: LuskoWriterDictionary {
        let _ = service.dictionaryRevision
        return service.dictionary.snapshot
    }

    var body: some View {
        let current = dictionary
        LuskoWriterPageColumn {
            // On Lusko's narrowest page the three tabs take the whole column, so the count goes under them.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    tabs(current)
                    Spacer(minLength: 0)
                    LuskoWriterCaption(LuskoWriterStrings.dictCount(current.words.count, current.forcedPairs.count)).fixedSize()
                }
                VStack(alignment: .leading, spacing: 6) {
                    tabs(current)
                    LuskoWriterCaption(LuskoWriterStrings.dictCount(current.words.count, current.forcedPairs.count))
                }
            }
            switch tab {
            case .words: wordsSection(current)
            case .forced: forcedSection(current)
            case .undone: undoneSection(current)
            }
            if let notice { LuskoWriterWarningText(notice).padding(.horizontal, 2) }
            builtInGroup(current)
            LuskoWriterGroup {
                HStack(spacing: 14) {
                    LuskoWriterCaption(LuskoWriterStrings.dictSnippetsNote).frame(maxWidth: .infinity, alignment: .leading)
                    Button(LuskoWriterStrings.dictOpenSnippets, action: openSnippets).controlSize(.small)
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
            }
        }
    }

    private func tabs(_ current: LuskoWriterDictionary) -> some View {
        Picker(LuskoWriterStrings.pageDictionary, selection: $tab) {
            Text(LuskoWriterStrings.dictTab(LuskoWriterStrings.dictTabWords, current.words.count)).tag(Tab.words)
            Text(LuskoWriterStrings.dictTab(LuskoWriterStrings.dictTabForced, current.forcedPairs.count)).tag(Tab.forced)
            Text(LuskoWriterStrings.dictTab(LuskoWriterStrings.dictTabUndone, current.suppressed.count)).tag(Tab.undone)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }

    // MARK: the three lists

    private func wordsSection(_ current: LuskoWriterDictionary) -> some View {
        LuskoWriterSection(title: LuskoWriterStrings.dictWordsHeader) {
            LuskoWriterGroup {
                VStack(alignment: .leading, spacing: 10) {
                    if current.words.isEmpty {
                        LuskoWriterCaption(LuskoWriterStrings.dictWordsEmpty)
                    } else {
                        chips(current.words) { word in
                            notice = service.dictionary.remove(word) ? nil : LuskoWriterStrings.dictRefusedSaving
                        }
                    }
                    HStack(spacing: 8) {
                        TextField(LuskoWriterStrings.dictAddWordPlaceholder, text: $newWord)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit(addWord)
                        Button(LuskoWriterStrings.dictAdd, action: addWord)
                            .disabled(newWord.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
            }
        }
    }

    private func forcedSection(_ current: LuskoWriterDictionary) -> some View {
        LuskoWriterSection(title: LuskoWriterStrings.dictForcedHeader) {
            LuskoWriterGroup {
                if current.forcedPairs.isEmpty {
                    LuskoWriterCaption(LuskoWriterStrings.dictForcedEmpty).padding(.horizontal, 12).padding(.vertical, 10)
                } else {
                    ForEach(Array(current.forcedPairs.enumerated()), id: \.element.from) { index, pair in
                        if index > 0 { LuskoWriterRowDivider() }
                        HStack(spacing: 8) {
                            Text(pair.from).foregroundStyle(.secondary)
                            Image(systemName: "arrow.right").font(.system(size: 10)).foregroundStyle(.secondary)
                            Text(pair.to)
                            Spacer(minLength: 8)
                            removeButton(pair.from) { remove(forced: pair.from) }
                        }
                        .padding(.leading, 12).padding(.trailing, 8)
                        .frame(minHeight: 30)
                    }
                }
                Divider()
                HStack(spacing: 8) {
                    TextField(LuskoWriterStrings.dictFromPlaceholder, text: $fromWord).textFieldStyle(.roundedBorder)
                    Image(systemName: "arrow.right").font(.system(size: 10)).foregroundStyle(.secondary)
                    TextField(LuskoWriterStrings.dictToPlaceholder, text: $toWord).textFieldStyle(.roundedBorder)
                        .onSubmit(addForced)
                    Button(LuskoWriterStrings.dictAdd, action: addForced)
                        .disabled(fromWord.trimmingCharacters(in: .whitespaces).isEmpty
                                  || toWord.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
            }
        }
    }

    private func undoneSection(_ current: LuskoWriterDictionary) -> some View {
        LuskoWriterSection(title: LuskoWriterStrings.dictSuppressedHeader) {
            LuskoWriterGroup {
                VStack(alignment: .leading, spacing: 10) {
                    if !current.suppressed.isEmpty {
                        chips(current.suppressed.sorted()) { word in
                            notice = service.dictionary.unsuppress(word) ? nil : LuskoWriterStrings.dictRefusedSaving
                        }
                    }
                    LuskoWriterCaption(LuskoWriterStrings.dictSuppressedDetail)
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: the built-in table

    private func builtInGroup(_ current: LuskoWriterDictionary) -> some View {
        let typed = lookupWord.trimmingCharacters(in: .whitespaces)
        return LuskoWriterGroup {
            LuskoWriterRow(title: LuskoWriterStrings.dictBuiltInToggle,
                           detail: LuskoWriterStrings.dictBuiltInDetail(LuskoWriterBuiltInCorrections.count, sample: LuskoWriterBuiltInCorrections.sample)) {
                LuskoWriterSwitch(title: LuskoWriterStrings.dictBuiltInToggle,
                                  isOn: Binding(get: { current.builtInEnabled },
                                                set: { notice = service.dictionary.setBuiltIn($0) ? nil : LuskoWriterStrings.dictRefusedSaving }))
            }
            LuskoWriterRowDivider()
            HStack(spacing: 10) {
                TextField(LuskoWriterStrings.dictLookupPlaceholder, text: $lookupWord)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 180)
                    .disabled(!current.builtInEnabled)
                if !typed.isEmpty {
                    LuskoWriterCaption(LuskoWriterBuiltInCorrections.lookup(typed).map { LuskoWriterStrings.dictLookupFound(typed, $0) }
                                       ?? LuskoWriterStrings.dictLookupMissing)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
        }
    }

    // MARK: pieces

    private func chips(_ words: [String], remove: @escaping (String) -> Void) -> some View {
        LuskoWriterFlowLayout {
            ForEach(words, id: \.self) { word in
                HStack(spacing: 4) {
                    Text(word).lineLimit(1)
                    removeButton(word) { remove(word) }
                }
                .padding(.leading, 10).padding(.trailing, 4)
                .frame(height: 24)
                .background(LuskoWriterInk.fill, in: Capsule())
            }
        }
    }

    private func removeButton(_ word: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 16, height: 16)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(LuskoWriterStrings.dictRemove)
        .accessibilityLabel("\(LuskoWriterStrings.dictRemove) \(word)")
    }

    // MARK: actions

    private func addWord() {
        let word = newWord.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty else { return }
        if service.dictionary.snapshot.contains(word) { newWord = ""; return }
        if !LuskoWriterDictionary.isValidWord(word) { notice = LuskoWriterStrings.dictRefusedWord; return }
        if service.dictionary.add(word) { newWord = ""; notice = nil } else { notice = LuskoWriterStrings.dictRefusedSaving }
    }

    private func addForced() {
        if service.dictionary.addForced(from: fromWord, to: toWord) {
            fromWord = ""
            toWord = ""
            notice = nil
        } else {
            notice = LuskoWriterStrings.dictRefusedForced
        }
    }

    private func remove(forced from: String) {
        notice = service.dictionary.removeForced(from: from) ? nil : LuskoWriterStrings.dictRefusedSaving
    }

    private func openSnippets() {
        SettingsRouter.shared.request(AppFeature.textSnippets.settingsDestination)
        (NSApp.delegate as? AppDelegate)?.openSettingsWindow()
    }
}
