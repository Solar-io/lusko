// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// First Run (docs/lusko/filer-design/First-Run.dc.html; docs/lusko/WPN-FILER-REBUILD.md Slice 10, rewritten in §0.13). APP-ONLY. It draws `FilerFirstRunModel`: one column, one question at
// a time, nothing else in the window, because the first minute has one job. The board's folder rows and drop well are kept; its sample reader and starter rules went with the rewrite, and
// the three questions end on Workbench with the person's prompt loaded. Every step has a way on, so a missing or failing provider is never a dead end.

import AppKit
import SwiftUI

struct FilerFirstRunView: View {
    @ObservedObject var model: FilerFirstRunModel
    @ObservedObject var service: FilerService
    @State private var confirmingStartOver = false
    @AccessibilityFocusState private var headingFocused: Bool

    private var providerReady: Bool { service.providerSummary.ready }

    var body: some View {
        GeometryReader { proxy in
            VStack(alignment: .leading, spacing: 0) {
                heading
                content.padding(.top, 20)
                footer.padding(.top, 14)
            }
            .frame(width: 540)
            .padding(.top, proxy.size.height < 700 ? 34 : 72)
            .padding(.bottom, 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .topTrailing) { wayOut }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(LuskoToolWords.text("First Run"))
        .accessibilityIdentifier(FilerIdentifiers.firstRun)
        .onChange(of: model.step) { _, _ in headingFocused = true }
        .confirmationDialog(LuskoToolWords.text("Start over?"), isPresented: $confirmingStartOver) {
            Button(LuskoToolWords.text("Start Over"), role: .destructive) { service.startOver() }
        } message: {
            Text(service.startOverLoss ?? "")
        }
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 0) {
            FilerBrandTile().accessibilityHidden(true)
            Text(model.step.counter)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(FilerTheme.t3)
                .padding(.top, 16)
                .accessibilityIdentifier(model.step.identifier)
            Text(model.step.title)
                .font(.system(size: 22, weight: .semibold))
                .padding(.top, 2)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($headingFocused)
                .accessibilityIdentifier(FilerIdentifiers.title)
            Text(model.step.detail)
                .font(.system(size: 14))
                .lineSpacing(3)
                .foregroundStyle(FilerTheme.t2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
        }
    }

    @ViewBuilder private var content: some View {
        switch model.step {
        case .provider: FilerFirstRunProviderStep(service: service, ready: providerReady)
        case .folder: FilerFirstRunFolderStep(model: model, service: service)
        case .output: FilerFirstRunOutputStep(model: model, service: service)
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Text(FilerFirstRun.wayOut)
                .font(.system(size: 12))
                .foregroundStyle(FilerTheme.t3)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 12)
            if model.step != .provider {
                Button(LuskoToolWords.text("Back")) { model.back() }
                    .buttonStyle(FilerPillButtonStyle())
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier(FilerIdentifiers.firstRunBack)
            }
            // The local path sits beside setup, not behind it: no provider never holds a person at step 1.
            if model.offersContinueWithoutAI(providerReady: providerReady) {
                Button(FilerFirstRun.continueWithoutAI) { service.finishFirstRun(landing: FilerFirstRun.withoutAILanding) }
                    .buttonStyle(FilerPillButtonStyle())
                    .help(FilerFirstRun.continueWithoutAIHelp)
                    .accessibilityHint(FilerFirstRun.continueWithoutAIHelp)
                    .accessibilityIdentifier(FilerIdentifiers.firstRunWithoutAI)
            }
            Button(model.step == .output ? LuskoToolWords.text("Open Workbench") : LuskoToolWords.text("Continue")) {
                if model.step == .output { service.finishFirstRun() } else { model.next() }
            }
            .buttonStyle(FilerPillButtonStyle(prominent: true))
            .keyboardShortcut(.defaultAction)
            .disabled(!model.canContinue(providerReady: providerReady))
            .accessibilityIdentifier(FilerIdentifiers.firstRunContinue)
        }
    }

    /// The window's corner, where it is out of the way of the question: always a way past it.
    private var wayOut: some View {
        HStack(spacing: 14) {
            if model.hasChoices || service.startOverLoss != nil {
                Button(LuskoToolWords.text("Start Over")) {
                    if service.startOverLoss == nil { service.startOver() } else { confirmingStartOver = true }
                }
                .buttonStyle(FilerLinkButtonStyle())
                .help(LuskoToolWords.text("Clears what is chosen here, every rule, every watched folder and every open proposal. Your files stay where they are."))
                .accessibilityIdentifier(FilerIdentifiers.firstRunStartOver)
            }
            Button(LuskoToolWords.text("Skip Setup")) { service.finishFirstRun() }
                .buttonStyle(FilerLinkButtonStyle())
                .help(LuskoToolWords.text("Goes to Workbench with what is chosen so far. It asks for anything still missing."))
                .accessibilityIdentifier(FilerIdentifiers.firstRunSkip)
        }
        .padding(.top, 16)
        .padding(.trailing, 18)
    }
}

/// Filer's tile: the sliders on Lusko's amber, the app tile every Lusko window uses.
struct FilerBrandTile: View {
    var body: some View {
        Canvas { context, _ in
            let origin = CGPoint(x: 9, y: 9)
            for x in [6.0, 15.8, 25.6] {
                let rail = Path(roundedRect: CGRect(x: origin.x + x, y: origin.y + 5, width: 2.4, height: 24), cornerRadius: 1.2)
                context.fill(rail, with: .color(LuskoTheme.onAccent.opacity(0.35)))
            }
            for (x, y) in [(2.7, 11.0), (12.5, 20.0), (22.3, 8.0)] {
                let knob = Path(roundedRect: CGRect(x: origin.x + x, y: origin.y + y, width: 9, height: 5), cornerRadius: 1.8)
                context.fill(knob, with: .color(LuskoTheme.onAccent))
            }
        }
        .frame(width: 52, height: 52)
        .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(LuskoTheme.accent))
    }
}

// MARK: - provider

/// The AI section Filer's settings use, as it is, with one line saying where the step stands.
private struct FilerFirstRunProviderStep: View {
    @ObservedObject var service: FilerService
    let ready: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // The form's own group is the card, so it sits on the column's edges and not inside a second box.
            Form { FilerModelSetup(service: service) }
                .formStyle(.mixer)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, -20)
                .padding(.top, -20)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: ready ? "checkmark.circle.fill" : "circle.dotted")
                    .font(.system(size: 12))
                    .foregroundStyle(ready ? FilerTheme.acct : FilerTheme.t3)
                    .accessibilityHidden(true)
                Text(FilerFirstRun.providerLine(ai: service.effectiveConfig.ai, ready: ready, name: service.providerSummary.name, problem: service.providerSummary.problem))
                    .font(.system(size: 13, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(FilerIdentifiers.firstRunProvider)
        }
    }
}

// MARK: - folder

private struct FilerFirstRunFolderStep: View {
    @ObservedObject var model: FilerFirstRunModel
    @ObservedObject var service: FilerService
    private let suggested = FilerFirstRun.suggestedFolders()

    /// A folder of the person's own stands as its own row, so it can be seen chosen, and comes back when First Run is opened again.
    private var rows: [(name: String, path: String)] {
        suggested + (model.folder.isEmpty || suggested.contains { $0.path == model.folder } ? [] : [(FilerFolderPolicy.displayName(for: model.folder), model.folder)])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !rows.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.path) { index, row in
                        FilerFirstRunFolderRow(name: row.name, path: row.path, chosen: model.folder == row.path, words: model.folder == row.path ? countWords : nil) { model.choose(folder: row.path) }
                        if index < rows.count - 1 { Rectangle().fill(FilerTheme.hair).frame(height: 1) }
                    }
                }
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(FilerTheme.card))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(FilerTheme.line, lineWidth: 0.5))
                .accessibilityElement(children: .contain)
                .accessibilityLabel(LuskoToolWords.text("Folder to read"))
            }
            FilerFirstRunWell(title: LuskoToolWords.text("Drop a folder here, or choose another"), identifier: FilerIdentifiers.firstRunChoose, choose: choose) { model.choose(folder: $0) }
            if let notice { FilerInlineNotice(text: notice, identifier: FilerIdentifiers.firstRunCount) }
            Spacer(minLength: 0)
        }
    }

    private var countWords: String? {
        guard let counted = model.folderCount else { return LuskoToolWords.text("Counting…") }
        return counted.problem == nil && counted.count > 0 ? counted.words : nil
    }

    private var notice: String? {
        guard let counted = model.folderCount, counted.problem != nil || counted.count == 0 else { return nil }
        return counted.words
    }

    private func choose() {
        FilerFolderPanel.choose(message: LuskoToolWords.text("Choose a folder to try. Nothing in it moves."), service: service) { model.choose(folder: $0) }
    }
}

/// The board's `.frow`: a radio, the folder, and what counting it found.
private struct FilerFirstRunFolderRow: View {
    let name: String
    let path: String
    let chosen: Bool
    let words: String?
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                ZStack {
                    Circle().strokeBorder(chosen ? FilerTheme.acc : FilerTheme.t3, lineWidth: 1.5)
                    if chosen {
                        Circle().fill(FilerTheme.acc)
                        Circle().fill(FilerTheme.onAcc).frame(width: 5, height: 5)
                    }
                }
                .frame(width: 15, height: 15)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(name).font(.system(size: 13, weight: .medium)).foregroundStyle(FilerTheme.t1).lineLimit(1)
                    Text(path).font(.system(size: 12)).foregroundStyle(FilerTheme.t3).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 8)
                if let words { Text(words).font(.system(size: 12)).monospacedDigit().foregroundStyle(FilerTheme.t2).lineLimit(1).fixedSize() }
            }
            .padding(.horizontal, 13)
            .frame(height: 52)
            .background(chosen ? FilerTheme.sel : (hovering ? FilerTheme.hov : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(name)
        .accessibilityValue(words.map { "\(path), \($0)" } ?? path)
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityIdentifier(FilerIdentifiers.firstRunFolder(name))
    }
}

/// The board's `.well`: drop a folder on it, or click to choose one.
private struct FilerFirstRunWell: View {
    let title: String
    let identifier: String
    let choose: () -> Void
    let take: (String) -> Void
    @State private var targeted = false
    @State private var hovering = false

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 8) {
                Image(systemName: "square.and.arrow.down").font(.system(size: 13)).accessibilityHidden(true)
                Text(title).font(.system(size: 13))
            }
            .foregroundStyle(hovering ? FilerTheme.t1 : FilerTheme.t2)
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(targeted || hovering ? FilerTheme.acc : FilerTheme.line, style: StrokeStyle(lineWidth: targeted ? 2 : 1, dash: [4, 3])))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url, FilerDiscovery.isDirectory(url.path) else { return }
                let path = (url.path as NSString).abbreviatingWithTildeInPath
                Task { @MainActor in take(path) }
            }
            return true
        }
        .accessibilityLabel(title)
        .accessibilityIdentifier(identifier)
    }
}

// MARK: - output

private struct FilerFirstRunOutputStep: View {
    @ObservedObject var model: FilerFirstRunModel
    @ObservedObject var service: FilerService

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !model.output.isEmpty {
                HStack(spacing: 11) {
                    Image(systemName: "folder")
                        .font(.system(size: 16))
                        .foregroundStyle(FilerTheme.t2)
                        .frame(width: 34, height: 34)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(FilerTheme.ctl))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(FilerFolderPolicy.displayName(for: model.output)).font(.system(size: 13, weight: .medium)).lineLimit(1)
                        Text(model.output).font(.system(size: 12)).foregroundStyle(FilerTheme.t3).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 8)
                    if model.looking {
                        Text(LuskoToolWords.text("Looking\u{2026}")).font(.system(size: 12)).foregroundStyle(FilerTheme.t2)
                    } else if model.outputLook?.isEmpty == true, model.outputLook?.problem == nil {
                        Text(LuskoToolWords.text("Empty")).font(.system(size: 12)).foregroundStyle(FilerTheme.t2).accessibilityIdentifier(FilerIdentifiers.firstRunOutputLook)
                    }
                }
                .padding(.horizontal, 13)
                .frame(height: 52)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(FilerTheme.card))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(FilerTheme.line, lineWidth: 0.5))
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier(FilerIdentifiers.firstRunOutput)
            }
            FilerFirstRunWell(title: model.output.isEmpty ? LuskoToolWords.text("Drop a folder here, or choose one") : LuskoToolWords.text("Drop a folder here, or choose another"),identifier: FilerIdentifiers.firstRunChoose, choose: choose) { model.choose(output: $0) }
            lookLine
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private var lookLine: some View {
        if let look = model.outputLook {
            if look.problem != nil {
                FilerInlineNotice(text: look.words, identifier: FilerIdentifiers.firstRunOutputLook)
            } else if !look.isEmpty {
                Text(look.words)
                    .font(.system(size: 12))
                    .foregroundStyle(FilerTheme.t2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(FilerIdentifiers.firstRunOutputLook)
            }
        } else if model.output.isEmpty {
            Text(LuskoToolWords.text("The panel can make a new folder.")).font(.system(size: 12)).foregroundStyle(FilerTheme.t3)
        }
    }

    private func choose() {
        FilerFolderPanel.choose(message: LuskoToolWords.text("Choose an empty folder for the result, or make a new one."),service: service) { model.choose(output: $0) }
    }
}
