// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G1. The "Send to" control the three screenshot surfaces render
// (docs/lusko/WPG-SHOTTR.md §4.2, §6 U4, U5, U7). APP-ONLY.
//
// One view, one line in each upstream surface. It draws nothing at all while
// Capture+ is uninstalled (it watches the same install flag the hub writes), so
// uninstalling removes the control without a relaunch.
//
// `source` is called only when the user picks a destination, never while
// drawing, so a history row costs nothing until it is used.

import SwiftUI

struct LuskoSendControl: View {
    let source: () -> LuskoSendSource?
    /// Square size of the icon, so the control matches its neighbours: 24 in
    /// the editor, 22 or 28 in the preview, 16 on a history row.
    var side: CGFloat = 24
    /// G3: the editor passes a way to take the ruler's marks as annotations;
    /// the thumbnail and the history have none.
    var imprint: (([LuskoImprintMark]) -> Bool)?
    /// G5: the editor passes its model for the "Capture+ tools" menu (resize,
    /// print, reset crop, joined text, open image). Nil on the thumbnail and history.
    var editor: ScreenshotEditorModel?
    /// G5: the thumbnail asks for the two text buttons (copy text, read QR).
    var readers = false
    /// The editor's floating bar draws each control as its own round button (docs/design/apps, Capture+).
    var circled = false

    @AppStorage(AppFeature.capturePlus.availabilityKey) private var installed = false
    @ObservedObject private var service = LuskoCapturePlusService.shared
    @State private var resizing = false
    @State private var expanding = false
    @State private var gifHold = 1.0

    var body: some View {
        if installed {
            HStack(spacing: circled ? 8 : 2) {
            // G2: the colour inspector opens from the same seam, so it costs no
            // upstream marker of its own.
            Button {
                guard let source = source() else {
                    NSSound.beep()
                    return
                }
                LuskoInspectorWindowController.open(image: source.image, scale: source.scale, imprint: imprint)
            } label: {
                Image(systemName: "eyedropper")
                    .frame(width: side, height: side)
            }
            .buttonStyle(.plain)
            .screenshotSafeHelp(LuskoCapturePlusStrings.inspectHelp)
            .accessibilityLabel(LuskoCapturePlusStrings.inspect)
            .modifier(LuskoSendCircle(on: circled, side: side))
            Menu {
                let destinations = service.config.destinations
                if destinations.isEmpty {
                    Text(LuskoCapturePlusStrings.sendNone)
                }
                ForEach(destinations, id: \.id) { destination in
                    Button(destination.label) {
                        guard let source = source() else {
                            NSSound.beep()
                            return
                        }
                        service.send(source, to: destination)
                    }
                }
            } label: {
                Image(systemName: "tray.and.arrow.up")
                    .frame(width: side, height: side)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(circled ? .hidden : .visible)
            .tint(circled ? LuskoTheme.ink2 : nil)
            .fixedSize()
            .screenshotSafeHelp(LuskoCapturePlusStrings.sendHelp)
            .accessibilityLabel(LuskoCapturePlusStrings.sendMenu)
            .modifier(LuskoSendCircle(on: circled, side: side))
            if readers {
                Button {
                    guard let source = source() else { NSSound.beep(); return }
                    LuskoThumbnailReaders.copyText(from: source.image)
                } label: {
                    Image(systemName: "text.viewfinder").frame(width: side, height: side)
                }
                .buttonStyle(.plain)
                .screenshotSafeHelp(LuskoCapturePlusStrings.thumbnailOCR)
                .accessibilityLabel(LuskoCapturePlusStrings.thumbnailOCR)
                Button {
                    guard let source = source() else { NSSound.beep(); return }
                    LuskoThumbnailReaders.readQR(from: source.image)
                } label: {
                    Image(systemName: "qrcode.viewfinder").frame(width: side, height: side)
                }
                .buttonStyle(.plain)
                .screenshotSafeHelp(LuskoCapturePlusStrings.thumbnailQR)
                .accessibilityLabel(LuskoCapturePlusStrings.thumbnailQR)
            }
            if let editor {
                toolsMenu(editor)
            }
            }
        }
    }

    @ViewBuilder
    private func toolsMenu(_ model: ScreenshotEditorModel) -> some View {
        Menu {
            Button(LuskoCapturePlusStrings.resize) { resizing = true }
            Button(LuskoCapturePlusStrings.print) { runPrint(model) }
            Button(LuskoCapturePlusStrings.resetCrop) {
                if model.luskoResetCrop() {
                    QuickToolHUD.show(icon: "crop", message: LuskoCapturePlusStrings.resetCropDone)
                } else {
                    NSSound.beep()
                    QuickToolHUD.show(icon: "crop", message: LuskoCapturePlusStrings.resetCropNothing)
                }
            }
            Button(LuskoCapturePlusStrings.copyJoinedText) {
                if !model.luskoCopySelectedTextJoined() { NSSound.beep() }
            }
            Divider()
            Button(LuskoCapturePlusStrings.expandCanvas) { expanding = true }
            Menu(LuskoCapturePlusStrings.addCapture) {
                ForEach(LuskoCombineEdge.allCases, id: \.self) { edge in
                    Menu(LuskoCapturePlusStrings.addCaptureEdge(edge)) {
                        sourceButtons { picked in
                            if !model.luskoAddCapture(picked, edge: edge) { failed(LuskoCapturePlusStrings.addCaptureFailed) }
                        }
                    }
                }
            }
            Menu(LuskoCapturePlusStrings.beforeAfterGIF) {
                Picker(LuskoCapturePlusStrings.gifHold, selection: $gifHold) {
                    ForEach([0.5, 1.0, 2.0, 3.0], id: \.self) { Text(LuskoCapturePlusStrings.holdFormat($0)).tag($0) }
                }
                Divider()
                Text(LuskoCapturePlusStrings.gifBeforeIs)
                sourceButtons { picked in
                    if let problem = model.luskoSaveBeforeAfterGIF(before: picked, holdSeconds: gifHold) { failed(problem) }
                }
            }
            Divider()
            Button(LuskoCapturePlusStrings.openImage) { LuskoOpenFileController.chooseAndOpen() }
        } label: {
            Image(systemName: circled ? "ellipsis" : "ellipsis.circle")
                .frame(width: side, height: side)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(circled ? .hidden : .visible)
        .tint(circled ? LuskoTheme.ink2 : nil)
        .fixedSize()
        .screenshotSafeHelp(LuskoCapturePlusStrings.toolsHelp)
        .accessibilityLabel(LuskoCapturePlusStrings.toolsMenu)
        .modifier(LuskoSendCircle(on: circled, side: side))
        .onAppear { LuskoCropMemory.remember(model) }
        .background(
            // Command-Shift-P prints (matrix E24). A zero-size button carries the
            // shortcut so it works without opening the menu.
            Button("") { runPrint(model) }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true))
        .sheet(isPresented: $expanding) {
            let size = LuskoPixelSize(width: model.baseImage.width, height: model.baseImage.height)
            LuskoExpandSheet(original: size) { padding, fill in
                expanding = false
                if !model.luskoExpandCanvas(padding: padding, fill: fill) { failed(LuskoCapturePlusStrings.expandFailed) }
            } cancel: { expanding = false }
        }
        .sheet(isPresented: $resizing) {
            let size = LuskoPixelSize(width: model.baseImage.width, height: model.baseImage.height)
            LuskoResizeSheet(original: size, scale: model.scale) { target, keep in
                resizing = false
                if !model.luskoResize(to: target, keepOnScreenSize: keep) {
                    NSSound.beep()
                    QuickToolHUD.show(icon: "exclamationmark.triangle", message: LuskoCapturePlusStrings.resizeFailed)
                }
            } cancel: { resizing = false }
        }
    }

    /// The four places "the other picture" can come from.
    @ViewBuilder
    private func sourceButtons(_ use: @escaping (LuskoSendSource) -> Void) -> some View {
        Button(LuskoCapturePlusStrings.sourceNewCapture) { LuskoImageSources.load(.newCapture) { $0.map(use) } }
        Button(LuskoCapturePlusStrings.sourceClipboard) { LuskoImageSources.load(.clipboard) { $0.map(use) } }
        Button(LuskoCapturePlusStrings.sourceFile) { LuskoImageSources.load(.file) { $0.map(use) } }
        Menu(LuskoCapturePlusStrings.sourceHistory) {
            let recent = LuskoImageSources.recentScreenshots()
            if recent.isEmpty { Text(LuskoCapturePlusStrings.sourceHistoryEmpty) }
            ForEach(recent) { entry in
                Button(entry.createdAt.formatted(date: .abbreviated, time: .standard)) {
                    LuskoImageSources.load(.history(entry)) { $0.map(use) }
                }
            }
        }
    }

    private func failed(_ message: String) {
        NSSound.beep()
        QuickToolHUD.show(icon: "exclamationmark.triangle", message: message)
    }

    private func runPrint(_ model: ScreenshotEditorModel) {
        if !model.luskoPrint() {
            NSSound.beep()
            QuickToolHUD.show(icon: "exclamationmark.triangle", message: LuskoCapturePlusStrings.printFailed)
        }
    }
}

/// One round button of the floating bar, or the control as it was everywhere else.
private struct LuskoSendCircle: ViewModifier {
    let on: Bool
    let side: CGFloat

    func body(content: Content) -> some View {
        if on {
            content.luskoRoundButton(side: side)
        } else {
            content
        }
    }
}
