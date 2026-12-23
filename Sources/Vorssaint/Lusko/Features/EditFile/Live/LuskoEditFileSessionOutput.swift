// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Printing and sharing the picture as edited. Both work from the finished, flat picture, so what was covered or blurred
// cannot be uncovered on the other side. APP-ONLY.

import AppKit
import SwiftUI

extension LuskoEditFileSession {
    /// One page, the picture at its own size on paper, or smaller to fit, turned to suit its shape.
    func printPicture() {
        whenIdle { [self] in
            guard let window, window.attachedSheet == nil, let picture = finishedPicture() else { return }
            let info = NSPrintInfo.shared.copy() as! NSPrintInfo
            info.orientation = picture.width > picture.height ? .landscape : .portrait
            let area = info.imageablePageBounds, paper = info.paperSize
            (info.leftMargin, info.bottomMargin) = (area.minX, area.minY)
            (info.rightMargin, info.topMargin) = (paper.width - area.maxX, paper.height - area.maxY)
            (info.horizontalPagination, info.verticalPagination) = (.fit, .fit)
            (info.isHorizontallyCentered, info.isVerticallyCentered) = (true, true)
            let points = 72 / (header.dpi ?? 72)
            let size = NSSize(width: Double(picture.width) * points, height: Double(picture.height) * points)
            let view = NSImageView(frame: NSRect(origin: .zero, size: area.size))
            view.image = NSImage(cgImage: picture, size: size)
            view.imageScaling = .scaleProportionallyDown
            let operation = NSPrintOperation(view: view, printInfo: info)
            operation.jobTitle = (source.lastPathComponent as NSString).deletingPathExtension
            operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
        }
    }

    /// A copy in the chosen file type, in a folder of its own that macOS clears out, handed to the system's share menu.
    func share(from anchor: NSView) {
        whenIdle { [self, weak anchor] in
            guard !isSaving else { return }
            let format = format
            copyData { [weak self] made in
                guard let self else { return }
                guard let made else { return self.say(self.cannotWrite) }
                let folder = FileManager.default.temporaryDirectory
                    .appendingPathComponent("lusko-edit-share-\(UUID().uuidString)", isDirectory: true)
                do {
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                            attributes: [.posixPermissions: 0o700])
                    let url = try LuskoEditFilePlan.writeCopy(made.data, of: self.source, to: folder,
                                                              word: LuskoEditFileStrings.current.editedWord,
                                                              fileExtension: format.fileExtension)
                    guard let anchor, anchor.window != nil else { return }
                    LuskoEditFileSharing.shared.show(url, from: anchor)
                } catch {
                    self.say(LuskoEditFileStrings.current.editFailed)
                }
            }
        }
    }
}

/// macOS's share menu, with Lusko's own upload added while Share Files is set up to be used.
final class LuskoEditFileSharing: NSObject, NSSharingServicePickerDelegate {
    static let shared = LuskoEditFileSharing()
    private var picker: NSSharingServicePicker?

    func show(_ url: URL, from anchor: NSView) {
        let picker = NSSharingServicePicker(items: [url])
        picker.delegate = self
        self.picker = picker
        picker.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
    }

    func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker, sharingServicesForItems items: [Any],
                              proposedSharingServices proposedServices: [NSSharingService]) -> [NSSharingService] {
        guard AppFeature.shareFiles.isAvailable, let urls = items as? [URL],
              let icon = NSImage(systemSymbolName: "icloud.and.arrow.up", accessibilityDescription: nil) else { return proposedServices }
        let title = LuskoEditFileStrings.current.uploadWithLusko
        let upload = NSSharingService(title: title, image: icon, alternateImage: nil) {
            MainActor.assumeIsolated { LuskoShareFlow.start(urls) }
        }
        return [upload] + proposedServices
    }
}

/// The view the share menu hangs from, behind its button.
struct LuskoEditFileAnchor: NSViewRepresentable {
    final class Box { weak var view: NSView? }
    let box: Box

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        box.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) { box.view = view }
}
