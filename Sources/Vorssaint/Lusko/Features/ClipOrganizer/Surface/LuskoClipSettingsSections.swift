// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R10, R11 and R14 (docs/lusko/WPR-CLIPBOARD-PANEL.md §7). The Settings sections each of those packages owns: which colour formats a menu offers, how a code card
// looks, what else opens the panel, and which sites are not kept. APP-ONLY. Every value here is the owner's own key and every rule the owner's own function, so this file only draws.
//
//   LuskoClipDoubleTapSection        General, Opening        LuskoClipActivation, LuskoClipDoubleTap
//   LuskoClipExcludedSitesSection    Exclusions, sites       LuskoClipExclusionDefaults
//   LuskoClipCodeAppearanceSection   Appearance, Code        LuskoClipCodeOptions, LuskoClipCodeThemes
//   LuskoClipColorFormatsSection     Colors                  LuskoClipColorFormats

import AppKit
import SwiftUI
import UniformTypeIdentifiers

private func note(_ text: String) -> some View {
    Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
}

// MARK: - Opening

/// General, Opening. What opens the panel besides the shortcut (S19, G58).
struct LuskoClipDoubleTapSection: View {
    @AppStorage(LuskoClipActivation.enabledKey) private var enabled = false
    @AppStorage(LuskoClipActivation.modifierKey) private var modifier = LuskoClipActivation.defaultModifier.rawValue
    /// Input Monitoring is granted in System Settings, so it is read again when the app comes back.
    @State private var granted = LuskoClipDoubleTap.shared.inputMonitoringGranted

    private static let privacyPage = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_ListenEvent")

    var body: some View {
        Section(LuskoClipStrings.settingsOpening) {
            Toggle(LuskoClipStrings.doubleTapToggle, isOn: $enabled)
            if enabled {
                let available = LuskoClipActivation.available(strike: LuskoClipActivation.strikeModifiers())
                Picker(LuskoClipStrings.doubleTapModifier, selection: $modifier) {
                    ForEach(LuskoWriterDoubleTapModifier.allCases, id: \.rawValue) { choice in
                        let free = available.contains(choice)
                        Text(free ? LuskoClipActivation.name(choice) : LuskoClipStrings.doubleTapTaken(LuskoClipActivation.name(choice)))
                            .tag(choice.rawValue)
                            .disabled(!free)
                    }
                }
                if case .refused(let held) = LuskoClipActivation.decide() {
                    Label(LuskoClipActivation.refusal(for: held), systemImage: "exclamationmark.circle")
                        .foregroundStyle(LuskoClipTheme.amber)
                } else if !granted {
                    HStack {
                        Label(LuskoClipStrings.doubleTapNeedsPermission, systemImage: "exclamationmark.circle")
                            .foregroundStyle(LuskoClipTheme.amber)
                        Spacer(minLength: 8)
                        Button(LuskoClipStrings.doubleTapOpenPrivacy) {
                            if let page = Self.privacyPage { NSWorkspace.shared.open(page) }
                        }
                        .controlSize(.small)
                    }
                }
            }
            note(LuskoClipActivation.explanation)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            granted = LuskoClipDoubleTap.shared.inputMonitoringGranted
        }
    }
}

// MARK: - Excluded sites

/// Exclusions, sites (S18, G54). `setList` normalises a pattern and holds the cap, so what is shown is always read back from it.
struct LuskoClipExcludedSitesSection: View {
    @State private var sites = LuskoClipExclusionDefaults.list()
    @State private var draft = ""

    private var isFull: Bool { sites.count >= LuskoClipURLExclusion.maxPatterns }
    /// What Add would keep. A draft with no host in it adds nothing, so the button says so by staying off.
    private var canAdd: Bool { !isFull && LuskoClipURLExclusion.parse(draft) != nil }

    var body: some View {
        Section(LuskoClipStrings.settingsExcludedSites) {
            ForEach(sites, id: \.self) { site in
                HStack {
                    Text(site)
                    Spacer(minLength: 8)
                    Button { save(sites.filter { $0 != site }) } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                        .help(LuskoClipStrings.excludedSitesRemove(site))
                        .accessibilityLabel(LuskoClipStrings.excludedSitesRemove(site))
                }
            }
            HStack {
                TextField(LuskoClipStrings.settingsExcludedSites, text: $draft, prompt: Text(LuskoClipStrings.excludedSitesField))
                    .labelsHidden()
                    .disabled(isFull)
                    .onSubmit(add)
                Button(LuskoClipStrings.excludedSitesAdd, action: add).disabled(!canAdd)
            }
            if isFull { note(LuskoClipStrings.excludedSitesFull(LuskoClipURLExclusion.maxPatterns)) }
            note(LuskoClipExclusionDefaults.explanation)
        }
    }

    private func add() {
        guard canAdd else { return }
        let site = draft
        draft = ""
        save(sites + [site])
    }

    private func save(_ list: [String]) {
        LuskoClipExclusionDefaults.setList(list)
        sites = LuskoClipExclusionDefaults.list()
    }
}

// MARK: - Code

/// Appearance, Code (S13, G49, G50). A card reads these keys as it draws, so a pinned panel beside Settings changes too.
struct LuskoClipCodeAppearanceSection: View {
    @AppStorage(LuskoClipCodeOptions.themeKey) private var theme = LuskoClipCodeThemes.defaultID
    @AppStorage(LuskoClipCodeOptions.fontKey) private var font = ""
    @AppStorage(LuskoClipCodeOptions.autoDetectKey) private var autoDetect = true

    var body: some View {
        Section(LuskoClipStrings.settingsCode) {
            Picker(LuskoClipStrings.codeTheme, selection: $theme) {
                ForEach(LuskoClipCodeThemes.all, id: \.id) { Text($0.name).tag($0.id) }
            }
            Picker(LuskoClipStrings.codeFont, selection: $font) {
                ForEach(LuskoClipCodeOptions.fonts, id: \.id) { Text($0.title).tag($0.id) }
            }
            LuskoClipCodeSample(theme: LuskoClipCodeThemes.theme(id: theme), font: LuskoClipCodeOptions.font(size: 13))
            Toggle(LuskoClipStrings.codeAutoDetect, isOn: $autoDetect)
        }
    }
}

/// A code card as the panel draws it: the same scanner and theme, on the panel's own dark ground whatever the Settings window's appearance is, in a dashed frame.
private struct LuskoClipCodeSample: View {
    let theme: LuskoClipCodeTheme
    let font: NSFont

    private static let code = LuskoClipStrings.codeSample
    private static let tokens = LuskoClipCodeTokens.lines(excerpt: code, language: "swift")

    private var lines: [AttributedString] {
        zip(Self.code.split(separator: "\n", omittingEmptySubsequences: false), Self.tokens).map { line, tokens in
            let text = NSMutableAttributedString(string: String(line), attributes: [.foregroundColor: theme.plain.color])
            for token in tokens { text.addAttribute(.foregroundColor, value: theme.color(token.kind).color, range: NSRange(location: token.start, length: token.length)) }
            return AttributedString(text)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line).lineLimit(1).truncationMode(.tail)
            }
        }
        .font(Font(font))
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: LuskoClipPalette.panelSolidFill.color), in: RoundedRectangle(cornerRadius: LuskoClipTheme.panelRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: LuskoClipTheme.panelRadius, style: .continuous).strokeBorder(Color.white.opacity(0.22), style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(LuskoClipStrings.codeSampleLabel(theme.name))
    }
}

// MARK: - Colors

/// Colors. The formats a color's menu offers, in the order it offers them (G46, G47). What is on sits first, in order, and takes the keys; what is off waits underneath. Each change is
/// written out through `save` at once, so a menu opened straight after reads the new order.
struct LuskoClipColorFormatsSection: View {
    @State private var rows = LuskoClipColorFormats.settingsRows()
    @State private var dragging: LuskoClipColorFamily?

    /// Every row shows this color in its own format, so the list says what each name gives you.
    private static let sample = LuskoClipColorParser.parse(LuskoClipStrings.colorFormatsSample)

    private var on: [LuskoClipColorFamily] { rows.filter(\.enabled).map(\.family) }
    private var off: [LuskoClipColorFamily] { rows.filter { !$0.enabled }.map(\.family) }

    var body: some View {
        Section {
            if on.isEmpty {
                note(LuskoClipStrings.colorFormatsNone)
            } else {
                ForEach(Array(on.enumerated()), id: \.element) { index, family in
                    row(family, enabled: true, key: LuskoClipColorFormats.shortcut(at: index).map(LuskoClipStrings.colorFormatKey))
                        .onDrag {
                            dragging = family
                            return NSItemProvider(object: family.rawValue as NSString)
                        } preview: {
                            Image(systemName: "line.3.horizontal").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).frame(width: 28, height: 28)
                        }
                        .onDrop(of: [.text], delegate: LuskoClipFormatDrop(target: family, dragging: $dragging) { moved, target in
                            save(LuskoClipColorFormats.moving(moved, to: target, in: on))
                        })
                        .accessibilityAction(named: Text(LuskoClipStrings.moveUp)) { shift(index, by: -1) }
                        .accessibilityAction(named: Text(LuskoClipStrings.moveDown)) { shift(index, by: 1) }
                }
            }
        } header: {
            Text(LuskoClipStrings.settingsColorFormats)
        } footer: {
            note(LuskoClipStrings.colorFormatsNote)
        }
        if !off.isEmpty {
            Section(LuskoClipStrings.colorFormatsOff) {
                ForEach(off, id: \.self) { family in row(family, enabled: false, key: nil) }
            }
        }
    }

    private func row(_ family: LuskoClipColorFamily, enabled: Bool, key: String?) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.tertiary)
                .opacity(enabled ? 1 : 0)
                .accessibilityHidden(true)
            Toggle(family.label, isOn: Binding(get: { enabled }, set: { save(LuskoClipColorFormats.setting(family, on: $0, in: on)) }))
                .toggleStyle(.checkbox)
                .lineLimit(1)
                .fixedSize()
            Spacer(minLength: 12)
            if let sample = Self.sample {
                Text(LuskoClipColorConvert.string(sample, as: family))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            // A column of its own, so the values line up with or without a key.
            Text(key ?? "")
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 26, alignment: .trailing)
        }
        .contentShape(Rectangle())
    }

    private func shift(_ index: Int, by step: Int) {
        guard on.indices.contains(index + step) else { return }
        save(LuskoClipColorFormats.moving(on[index], to: on[index + step], in: on))
    }

    private func save(_ list: [LuskoClipColorFamily]) {
        LuskoClipColorFormats.save(list)
        withAnimation(.easeOut(duration: LuskoClipMotion.hover)) { rows = LuskoClipColorFormats.settingsRows() }
    }
}

/// The row moves as the pointer reaches another, so the list shows the order that a release will keep.
private struct LuskoClipFormatDrop: DropDelegate {
    let target: LuskoClipColorFamily
    @Binding var dragging: LuskoClipColorFamily?
    let move: (LuskoClipColorFamily, LuskoClipColorFamily) -> Void

    func dropEntered(info: DropInfo) {
        if let dragging, dragging != target { move(dragging, target) }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: dragging == nil ? .forbidden : .move) }

    func performDrop(info: DropInfo) -> Bool {
        defer { dragging = nil }
        return dragging != nil
    }
}
