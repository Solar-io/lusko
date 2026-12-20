// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// `--writer-hud-gallery <state> <light|dark> [seconds]`: puts ONE Strike HUD state on screen over a stand-in text window, through
// the same classes the live flow uses, holds it, then exits. For screenshots against docs/design/screens (the window is Lusko's own,
// at the bottom centre of the main screen; it prints its rect in screencapture's top-left coordinates as `RECT x,y,w,h`). It never
// activates (accessory app), types nothing and reads no other app. Only the fixed test sentence below is ever shown.
//
// States: fixed, asked, working, manual-done, clean, problem, paused, blocked, undone, offer, dictionary.

import AppKit

enum LuskoWriterHUDGallery {
    static let flag = "--writer-hud-gallery"
    static let states = ["fixed", "asked", "working", "manual-done", "clean", "problem", "paused", "blocked", "undone", "offer", "dictionary"]
    static let sentence = "Did you receive the new mix? I think it's ready to send."

    static func run(_ args: [String]) -> Int32 {
        guard let state = args.first, states.contains(state) else {
            FileHandle.standardError.write(Data("usage: \(flag) <\(states.joined(separator: "|"))> <light|dark> [seconds]\n".utf8))
            return 2
        }
        let dark = args.dropFirst().first == "dark"
        let hold = args.dropFirst(2).first.flatMap(Double.init) ?? 3
        return MainActor.assumeIsolated { present(state: state, dark: dark, hold: hold) }
    }

    @MainActor
    private static func present(state: String, dark: Bool, hold: TimeInterval) -> Int32 {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main, let primary = NSScreen.screens.first else { return 1 }
        let visible = screen.visibleFrame
        let frame = CGRect(x: (visible.midX - 320).rounded(), y: visible.minY, width: 640, height: 300)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.level = .floating
        window.ignoresMouseEvents = true
        window.backgroundColor = dark ? NSColor(srgbRed: 0x1E / 255, green: 0x1E / 255, blue: 0x1E / 255, alpha: 1) : .white
        let font = NSFont.systemFont(ofSize: 15)
        let to = NSTextField(labelWithString: "To: Maya")
        to.font = .systemFont(ofSize: 12)
        to.textColor = .secondaryLabelColor
        to.frame = CGRect(x: 24, y: 300 - 40, width: 300, height: 16)
        let text = NSTextField(labelWithString: sentence)
        text.font = font
        text.textColor = .labelColor
        text.frame = CGRect(x: 24, y: 300 - 74, width: 600, height: 20)
        window.contentView?.addSubview(to)
        window.contentView?.addSubview(text)
        window.orderFrontRegardless()

        // Accessibility-space rects (top-left origin on the primary display) of words in the sentence, as a field would report them.
        let attributes: [NSAttributedString.Key: Any] = [.font: font]
        let lineHeight = ceil(font.ascender - font.descender + font.leading)
        func axRect(_ word: String) -> CGRect {
            let prefix = (sentence as NSString).range(of: word).location
            let x = frame.minX + 24 + 2 + (String(sentence.prefix(prefix)) as NSString).size(withAttributes: attributes).width
            let w = (word as NSString).size(withAttributes: attributes).width
            let top = frame.minY + 300 - 74 + 20 - (20 - lineHeight) / 2
            return CGRect(x: x, y: primary.frame.height - top, width: w, height: lineHeight)
        }
        // screencapture -R wants top-left points on the main display.
        print("RECT \(Int(frame.minX)),\(Int(primary.frame.height - frame.maxY)),\(Int(frame.width)),\(Int(frame.height))")
        fflush(stdout)

        let hud = LuskoWriterHUD()
        let offer = LuskoWriterOfferPill()
        let dictionary = LuskoWriterOfferHUD()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            MainActor.assumeIsolated {
                switch state {
                case "fixed":
                    LuskoWriterHUDAnchor.record(axRect: axRect("receive"))
                    hud.show(title: LuskoWriterStrings.hudFixed("Did you receive the new mix?"), detail: LuskoWriterStrings.hudRevertDetail,
                             seconds: hold)
                case "asked":
                    LuskoWriterHUDAnchor.record(axRect: axRect("receive"))
                    hud.show(title: LuskoWriterStrings.hudFixed("Did you receive the new mix?"), detail: LuskoWriterStrings.hudAskDetail,
                             seconds: hold)
                case "undone":
                    LuskoWriterHUDAnchor.record(axRect: axRect("receive"))
                    hud.show(title: LuskoWriterStrings.hudUndone, detail: LuskoWriterStrings.hudUndoneDetail, seconds: hold)
                case "working":
                    hud.show(title: LuskoWriterStrings.hudManualWorking, detail: LuskoWriterStrings.hudManualWorkingDetail, seconds: hold)
                case "manual-done": manual(.fixed(method: .ax, scope: .wholeField, edits: 4), hud, hold)
                case "clean": manual(.unchanged(scope: .wholeField), hud, hold)
                case "problem": manual(.failed(.axRejected), hud, hold)
                case "paused": manual(.refused(.paused), hud, hold)
                case "blocked": manual(.refused(.secureInput), hud, hold)
                case "offer":
                    offer.show(preview: LuskoWriterOfferPreview.text("Did you get the new mix?"),
                               keyName: LuskoWriterOfferPreview.keyName(LuskoWriterSettings().hotkeyBindings[.accept] ?? .none),
                               axRect: axRect("mix?"), startAX: axRect("Did"))
                default:
                    dictionary.show(word: "recieve") { false }
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3 + hold) { exit(0) }
        app.run()
        return 0
    }

    @MainActor
    private static func manual(_ outcome: LuskoWriterManualOutcome, _ hud: LuskoWriterHUD, _ hold: TimeInterval) {
        guard var content = LuskoWriterHUDContent.manual(outcome, noteSetting: true) else { return }
        content.seconds = hold
        hud.show(content, anchorAX: nil)
    }
}
