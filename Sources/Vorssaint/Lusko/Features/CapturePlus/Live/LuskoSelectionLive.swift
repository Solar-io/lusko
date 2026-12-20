// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G6. The live half of the selection extras (matrix rows C10 to C13;
// docs/lusko/WPG-SHOTTR.md section 23). APP-ONLY.
//
// The selection overlay (`ScreenshotSelectionController.swift`) keeps its selection
// rectangle and drag corners in private properties, so it calls the two functions
// below with those properties passed `inout`. Every decision is in
// `LuskoSelectionKeys.swift` and `LuskoSmartSelect.swift` (pure, tested); this file
// reads the event, copies the part of the picture the decision needs, and writes the
// answer back.
//
// Both only work while Capture+ is installed, and the smart ones only when the
// overlay has a picture to look at (the Freeze option, or the loupe, which loads a
// snapshot). With nothing to look at they say nothing and the key does what it
// always did.

import AppKit

@MainActor
enum LuskoSelectionLive {
    private static var installed: Bool { LuskoCapturePlusService.shared.isInstalled }

    /// A key pressed while a drag is in progress. True when it was ours: the
    /// rectangle, the drag corners and the pointer have been moved to match.
    ///
    /// After a key changes the rectangle, the drag's two corners are re-anchored to
    /// the new rectangle and the pointer is moved onto the far corner, so the next
    /// mouse movement continues from there instead of snapping back to the old shape.
    static func handleKey(_ event: NSEvent, selection: inout CGRect, dragOrigin: inout CGPoint?,
                          lastDragPoint: inout CGPoint, bounds: CGRect, image: CGImage?,
                          elements: [CGRect], screenFrame: CGRect) -> Bool {
        guard installed, dragOrigin != nil, event.type == .keyDown else { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let press = LuskoKeyPress(keyCode: Int(event.keyCode), character: event.charactersIgnoringModifiers?.lowercased(),
                                  command: flags.contains(.command), shift: flags.contains(.shift),
                                  option: flags.contains(.option), control: flags.contains(.control))
        guard let action = LuskoSelectionKeys.action(for: press) else { return false }
        guard selection.width >= LuskoSelectionKeys.minimumSide, selection.height >= LuskoSelectionKeys.minimumSide else {
            return false
        }
        let next: CGRect
        if action == .smartSelect {
            guard let image, let proposed = smartSelection(selection, in: image, viewSize: bounds.size, elements: elements) else {
                NSSound.beep()
                return true
            }
            next = ScreenshotSupport.clamp(proposed, to: bounds)
        } else {
            next = LuskoSelectionKeys.apply(action, to: selection, within: bounds)
        }
        guard next != selection else { return true }
        selection = next
        dragOrigin = CGPoint(x: next.minX, y: next.minY)
        lastDragPoint = CGPoint(x: next.maxX, y: next.maxY)
        warpPointer(toViewPoint: lastDragPoint, screenFrame: screenFrame)
        return true
    }

    /// A Command-click on the overlay. True when it was ours (the object was
    /// selected, or there is none and the click was swallowed with a beep), so the
    /// caller must not also capture the window under the pointer.
    static func commandClick(_ event: NSEvent, point: CGPoint, viewSize: CGSize, image: CGImage?,
                             confirm: (CGRect) -> Void) -> Bool {
        guard installed, event.modifierFlags.contains(.command), let image,
              let pixel = LuskoSmartSelect.pixel(fromView: point, viewSize: viewSize,
                                                 imageWidth: image.width, imageHeight: image.height),
              let window = LuskoSmartSelect.analysisWindow(around: pixel, imageWidth: image.width, imageHeight: image.height)
        else { return false }
        guard let crop = image.cropping(to: CGRect(x: window.x, y: window.y, width: window.width, height: window.height)),
              let buffer = LuskoPixelBuffer(image: crop),
              let object = LuskoSmartSelect.objectBounds(buffer, at: (x: pixel.x - window.x, y: pixel.y - window.y)) else {
            NSSound.beep()
            return true
        }
        let whole = LuskoPixelRect(x: object.x + window.x, y: object.y + window.y, width: object.width, height: object.height)
        confirm(LuskoSmartSelect.viewRect(fromPixels: whole, viewSize: viewSize,
                                          imageWidth: image.width, imageHeight: image.height))
        return true
    }

    // MARK: Smart select

    /// The view rectangle A proposes: the selection trimmed to its content and
    /// snapped to nearby window edges. Looks only inside the selection.
    private static func smartSelection(_ selection: CGRect, in image: CGImage, viewSize: CGSize,
                                       elements: [CGRect]) -> CGRect? {
        guard let area = LuskoSmartSelect.pixelRect(fromView: selection, viewSize: viewSize,
                                                    imageWidth: image.width, imageHeight: image.height),
              let crop = image.cropping(to: CGRect(x: area.x, y: area.y, width: area.width, height: area.height)),
              let buffer = LuskoPixelBuffer(image: crop) else { return nil }
        // Window frames in the crop's own pixels (they may start left of or above it).
        let local: [LuskoPixelRect] = elements.compactMap { frame in
            let scaleX = CGFloat(image.width) / viewSize.width
            let scaleY = CGFloat(image.height) / viewSize.height
            let x0 = Int((frame.minX * scaleX).rounded()) - area.x
            let y0 = Int((frame.minY * scaleY).rounded()) - area.y
            let x1 = Int((frame.maxX * scaleX).rounded()) - area.x
            let y1 = Int((frame.maxY * scaleY).rounded()) - area.y
            return x1 > x0 && y1 > y0 ? LuskoPixelRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0) : nil
        }
        guard let found = LuskoSmartSelect.propose(buffer, selection: LuskoPixelRect(x: 0, y: 0, width: buffer.width, height: buffer.height),
                                                   elements: local) else { return nil }
        let whole = LuskoPixelRect(x: found.x + area.x, y: found.y + area.y, width: found.width, height: found.height)
        return LuskoSmartSelect.viewRect(fromPixels: whole, viewSize: viewSize, imageWidth: image.width, imageHeight: image.height)
    }

    // MARK: Pointer

    /// Moves the system pointer onto a point of the overlay, so the drag carries on
    /// from the rectangle a key just produced. Warping generates no mouse event,
    /// which is what is wanted here.
    private static func warpPointer(toViewPoint point: CGPoint, screenFrame: CGRect) {
        guard !screenFrame.isEmpty, let mainHeight = NSScreen.screens.first?.frame.height else { return }
        let cocoa = CGPoint(x: screenFrame.minX + point.x, y: screenFrame.maxY - point.y)
        CGWarpMouseCursorPosition(CGPoint(x: cocoa.x, y: mainHeight - cocoa.y))
    }
}
