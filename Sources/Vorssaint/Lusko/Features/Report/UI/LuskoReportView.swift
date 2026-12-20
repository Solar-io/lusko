// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// "Report a Problem or Idea…": type, area, notes, optional email, the screenshot, and the list of what will be sent.
// A build without the report settings shows the report as text with "Copy report text" and never uploads.

import AppKit
import SwiftUI

struct LuskoReportView: View {
    typealias S = LuskoReportStrings

    let onClose: () -> Void
    /// The report window itself (a subject of its own, and the default when Settings is not open).
    let ownWindow: () -> NSWindow?
    let settingsWindow: () -> NSWindow?

    @State private var kind: ReportKind
    @State private var category = S.categories[0].id
    @State private var notes = ""
    @State private var email = ""
    @State private var attachScreenshot = false
    @State private var choices: [LuskoReportWindowChoice] = []
    @State private var selectedID: Int?
    /// The capture as taken, in memory only. What is previewed and sent is `shown`: this with the black-outs burned in.
    @State private var base: Data?
    @State private var blackouts: [CGRect] = []
    @State private var shown: Data?
    @State private var shownImage: NSImage?
    @State private var shotNote: String?
    @State private var capturing = false
    /// Bumped by every capture request; a result is used only if it is still the latest and its window is still selected.
    @State private var captureSeq = 0
    @State private var dragStart: CGPoint?
    @State private var dragNow: CGPoint?
    @State private var busy = false
    @State private var result: String?
    @State private var done = false
    @State private var problem: String?
    /// Recent error lines, loaded once when the window opens and shown before anything is sent or copied.
    @State private var errorsText = ""
    @State private var errorsLoaded = false
    @State private var attachErrors = true
    @State private var copied = false

    private let coordinator = LuskoReportCoordinator.shared

    init(initialKind: ReportKind, ownWindow: @escaping () -> NSWindow?, settingsWindow: @escaping () -> NSWindow?, onClose: @escaping () -> Void) {
        _kind = State(initialValue: initialKind)
        self.ownWindow = ownWindow
        self.settingsWindow = settingsWindow
        self.onClose = onClose
    }

    private var categoryLabel: String { S.categories.first { $0.id == category }?.label ?? S.categories[0].label }
    private var emailTrimmed: String { email.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var emailOK: Bool { emailTrimmed.isEmpty || ReportBundle.isPlausibleEmail(emailTrimmed) }
    private var canSend: Bool {
        !busy && !capturing && coordinator.isConfigured && emailOK
            && !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (!sendsScreenshot || shown != nil)
    }
    /// A bug always carries its screenshot (the server requires it); a feature only if ticked.
    private var sendsScreenshot: Bool { kind == .bug || attachScreenshot }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "bubble.left.and.text.bubble.right.fill").font(.title2).foregroundStyle(.tint)
                Text(S.windowTitle).font(.title2.weight(.semibold))
                Spacer()
            }
            .padding(.horizontal, 24).padding(.vertical, 16)
            Divider()
            if done { doneView } else { form }
        }
        .frame(width: 520, height: 600)
        .onAppear { startCapture(); loadErrors() }
    }

    private var form: some View {
        VStack(spacing: 0) {
            formScroll
            Divider()
            footer
        }
    }

    private var formScroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !coordinator.isConfigured { unavailable }

                Picker(S.kindLabel, selection: $kind) {
                    Text(S.kindBug).tag(ReportKind.bug)
                    Text(S.kindFeature).tag(ReportKind.feature)
                }
                .pickerStyle(.segmented)

                Picker(S.categoryLabel, selection: $category) {
                    ForEach(S.categories, id: \.id) { Text($0.label).tag($0.id) }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(S.notesLabel).font(.subheadline.weight(.medium))
                    TextEditor(text: $notes)
                        .font(.body)
                        .frame(height: 110)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(LuskoTheme.line))
                        .overlay(alignment: .topLeading) {
                            if notes.isEmpty {
                                Text(S.notesPlaceholder).foregroundStyle(.tertiary).padding(.top, 8).padding(.leading, 6).allowsHitTesting(false)
                            }
                        }
                }

                if coordinator.isConfigured {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(S.emailLabel).font(.subheadline.weight(.medium))
                        TextField("", text: $email).textFieldStyle(.roundedBorder).disableAutocorrection(true)
                        Text(emailOK ? S.emailNote : S.emailInvalid)
                            .font(.caption).foregroundStyle(emailOK ? Color.secondary : Color.red)
                    }
                }

                screenshotSection
                if coordinator.isConfigured { willSend } else { copyPreview }
                errorsSection
            }
            .padding(24)
        }
    }

    /// Pinned below the scrolling form so Send is always reachable, even on a small screen.
    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let problem { Text(problem).font(.callout).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button(S.close, action: onClose).keyboardShortcut(.cancelAction)
                if coordinator.isConfigured {
                    Button(busy ? S.sending : S.send) { send() }
                        .keyboardShortcut(.return, modifiers: .command)
                        .disabled(!canSend)
                } else {
                    Button(copied ? S.copied : S.copyText) { copyText() }
                        .keyboardShortcut(.return, modifiers: .command)
                }
            }
        }
        .padding(.horizontal, 24).padding(.vertical, 12)
    }

    private var screenshotSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(S.screenshotLabel).font(.subheadline.weight(.medium))
            if coordinator.isConfigured {
                if kind == .feature { Toggle(S.screenshotAttach, isOn: $attachScreenshot) }
                if sendsScreenshot { screenshotTools }
            }
        }
    }

    private var screenshotTools: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker(S.windowLabel, selection: $selectedID) {
                    ForEach(choices) { Text($0.title).tag(Optional($0.id)) }
                }
                .onChange(of: selectedID) { _, _ in recapture(screenRecording: false) }
                Button(S.retake) { recapture(screenRecording: false) }.disabled(capturing)
            }
            Text(S.defaultWindowNote).font(.caption).foregroundStyle(.secondary)

            if let image = shownImage {
                Image(nsImage: image).resizable().scaledToFit().frame(maxHeight: 220)
                    .overlay(blackoutCanvas)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(LuskoTheme.line))
                HStack {
                    Text(S.blackOutHint).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button(S.undo) { blackouts.removeLast(); refreshShown() }.disabled(blackouts.isEmpty)
                    Button(S.clearBlackouts) { blackouts = []; refreshShown() }.disabled(blackouts.isEmpty)
                }
            } else if !capturing && kind == .bug {
                Text(S.screenshotMissing).font(.caption).foregroundStyle(.secondary)
            }
            if let shotNote { Text(shotNote).font(.caption).foregroundStyle(.orange) }
            HStack(alignment: .top) {
                Button(S.useScreenRecording) { recapture(screenRecording: true) }.disabled(capturing)
                Text(S.screenRecordingHint).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    /// Draws the box being dragged. Finished boxes are not drawn here: they are in the picture's pixels.
    private var blackoutCanvas: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Color.clear
                if let a = dragStart, let b = dragNow {
                    Rectangle().stroke(Color.red, lineWidth: 1.5)
                        .background(Color.red.opacity(0.2))
                        .frame(width: abs(a.x - b.x), height: abs(a.y - b.y))
                        .offset(x: min(a.x, b.x), y: min(a.y, b.y))
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in dragStart = v.startLocation; dragNow = v.location }
                .onEnded { v in
                    if let px = base.flatMap(ReportRedaction.pixelSize),
                       let r = ReportRedaction.rect(from: v.startLocation, to: v.location, container: geo.size, imagePixels: px) {
                        blackouts.append(r)
                        refreshShown()
                    }
                    dragStart = nil; dragNow = nil
                })
        }
    }

    private var willSend: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(S.willSendHeading).font(.subheadline.weight(.medium))
            ForEach(items, id: \.self) { Label($0, systemImage: "doc").font(.caption).foregroundStyle(.secondary) }
            Text(S.willSendSealed).font(.caption).foregroundStyle(.secondary).padding(.top, 2)
        }
    }

    private var errorsToSend: String? { attachErrors && !errorsText.isEmpty ? errorsText : nil }

    private var fallbackText: String {
        ReportFallback.text(app: coordinator.appInfo, kind: kind, category: categoryLabel, notes: notes, recentErrors: errorsToSend)
    }

    private var items: [String] {
        var out = [S.willSendReport, S.willSendNotes]
        if sendsScreenshot { out.append(S.willSendScreenshot) }
        out.append(S.willSendContext)
        if errorsToSend != nil { out.append(S.willSendErrors) }
        return out
    }

    /// What "Copy report text" will put on the clipboard, shown first so nothing is copied unseen.
    private var copyPreview: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(S.copyPreviewHeading).font(.subheadline.weight(.medium))
            Text(fallbackText)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(LuskoTheme.line))
        }
    }

    private var errorsSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(S.errorsHeading).font(.subheadline.weight(.medium))
            if !errorsLoaded {
                ProgressView().controlSize(.small)
            } else if errorsText.isEmpty {
                Text(S.errorsNone).font(.caption).foregroundStyle(.secondary)
            } else {
                Toggle(S.errorsAttach, isOn: $attachErrors)
                Text(S.errorsNote).font(.caption).foregroundStyle(.secondary)
                ScrollView(.horizontal) {
                    Text(errorsText).font(.system(.caption2, design: .monospaced)).textSelection(.enabled)
                        .padding(8).opacity(attachErrors ? 1 : 0.4)
                }
                .frame(maxHeight: 110)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(LuskoTheme.line))
            }
        }
    }

    private var unavailable: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(S.unavailableTitle).font(.headline)
            Text(S.unavailableBody).font(.callout).foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }

    private var doneView: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "checkmark.circle.fill").font(.system(size: 44)).foregroundStyle(.green)
            Text(result ?? "").multilineTextAlignment(.center).font(.title3)
            HStack {
                Button(S.sendAnother) { reset() }
                Button(S.close, action: onClose).keyboardShortcut(.defaultAction)
            }
            Spacer()
        }
        .padding(24)
        .frame(maxWidth: .infinity)
    }

    // MARK: Actions

    private func loadErrors() {
        guard !errorsLoaded else { return }
        Task.detached(priority: .utility) {
            let text = LuskoReportCoordinator.recentErrors()
            await MainActor.run { errorsText = text; errorsLoaded = true }
        }
    }

    private func copyText() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(fallbackText, forType: .string)
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false }
    }

    private func reset() {
        notes = ""; email = ""; done = false; result = nil; problem = nil
    }

    // MARK: Screenshot

    private func startCapture() {
        guard coordinator.isConfigured else { return }
        choices = LuskoReportCapture.choices(settings: settingsWindow(), report: ownWindow())
        selectedID = choices.first?.id
        // After the window has drawn once, so that "this window" is not blank.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { recapture(screenRecording: false) }
    }

    private func recapture(screenRecording: Bool) {
        let fresh = LuskoReportCapture.choices(settings: settingsWindow(), report: ownWindow())
        if !fresh.isEmpty { choices = fresh }
        // Whatever was in flight is stale from here on, and so is the picture (and any boxes drawn on it).
        captureSeq += 1
        let seq = captureSeq, wantedID = selectedID
        setBase(nil)
        guard let window = choices.first(where: { $0.id == wantedID })?.window else {
            capturing = false
            return
        }
        capturing = true
        Task { @MainActor in
            let r = await LuskoReportCapture.capture(window, useScreenRecording: screenRecording)
            guard seq == captureSeq, wantedID == selectedID else { return }  // stale: a newer capture owns the state
            capturing = false
            setBase(r.png)
            shotNote = r.note
        }
    }

    /// The only place `base` changes: boxes drawn for one picture never apply to another.
    private func setBase(_ png: Data?) {
        base = png
        blackouts = []
        refreshShown()
    }

    /// What is previewed is what is sent: the capture with every black-out painted into its pixels.
    private func refreshShown() {
        guard let base else { shown = nil; shownImage = nil; return }
        shown = ReportRedaction.burn(base, rects: blackouts)
        shownImage = shown.flatMap(NSImage.init(data:))
    }

    private func send() {
        problem = nil
        let shot = sendsScreenshot ? shown : nil
        let submission = ReportSubmission(kind: kind, category: categoryLabel, notes: notes, email: emailTrimmed, screenshot: shot)
        busy = true
        Task { @MainActor in
            let outcome = await coordinator.submit(submission, errors: errorsToSend)
            busy = false
            switch outcome {
            case .sent(let id, let dup)?: result = dup ? S.sentDuplicate(id) : S.sent(id); done = true
            case .queued?: result = S.queued; done = true
            case .heldBack?: result = S.heldBack; done = true
            case .rejected(let message)?: problem = message
            case .queueFull?: problem = S.queueFull
            case .invalid(.badEmail)?: problem = S.emailInvalid
            case .invalid(.screenshotRequired)?: problem = S.screenshotMissing
            case nil: problem = S.notPrepared
            }
        }
    }
}
