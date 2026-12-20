// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R8 (docs/lusko/WPR-CLIPBOARD-PANEL.md §3.8, §6.2 RM25): the preview card's target, its placement, and what the item menu holds. Called from
// `LuskoClipBrowserTests.run`, so `./build.sh --test-suite=lusko-clip-browser` runs it, on that file's rig: a real store on a real queue. Every expectation is a hand-worked value.
// The mutation record is `Tests/LuskoClipBrowserMutations.sh`.

import AppKit
import Carbon.HIToolbox
import Foundation

enum LuskoClipCardTests {
    typealias Browser = LuskoClipBrowserTests

    /// Starts every case and returns how many it started, so the browser suite can count them.
    static func run(_ suite: TestSuite) -> Int {
        var ran = 0
        func named(_ name: String, _ body: @escaping () -> Void) { ran += 1; suite.run(name, body) }

        named("ClipBrowser.plainHoverFetchesNothing") { plainHoverFetchesNothing(suite) }
        named("ClipBrowser.optionHoverLeavesTheSelectionAlone") { optionHoverLeavesTheSelectionAlone(suite) }
        named("ClipBrowser.hoverIsThrottled") { hoverIsThrottled(suite) }
        named("ClipBrowser.crossingToAnotherListKeepsTheCard") { crossingToAnotherListKeepsTheCard(suite) }
        named("ClipBrowser.spaceCardFollowsTheSelection") { spaceCardFollowsTheSelection(suite) }
        named("ClipBrowser.spacePreviewsTheHoveredOrClickedRow") { spacePreviewsTheHoveredOrClickedRow(suite) }
        named("ClipBrowser.escapeClosesTheCardThenThePinnedPanel") { escapeClosesTheCardThenThePinnedPanel(suite) }
        named("ClipBrowser.spaceFollowsTheLatestInput") { spaceFollowsTheLatestInput(suite) }
        named("ClipBrowser.cardParsesRichOnlyWhenAsked") { cardParsesRichOnlyWhenAsked(suite) }
        named("ClipBrowser.aFormHoldsBackTheCard") { aFormHoldsBackTheCard(suite) }
        named("ClipBrowser.menuCoversThePane") { menuCoversThePane(suite) }
        named("ClipBrowser.proposalMarkCarriesItsID") { proposalMarkCarriesItsID(suite) }
        named("ClipBrowser.neverFlagIsReadWithoutTheBody") { neverFlagIsReadWithoutTheBody(suite) }
        named("ClipPanel.optionAloneAsksForTheCard") { optionAloneAsksForTheCard(suite) }
        named("ClipPanel.cardGoesOnTheSideWithRoom") { cardGoesOnTheSideWithRoom(suite) }
        named("ClipCards.cardFitsItsPicture") { cardFitsItsPicture(suite) }
        return ran
    }

    // MARK: Fixtures

    /// Three text rows and two code rows, code newest. History's first row is "c 11".
    @discardableResult
    private static func openPanel(_ rig: Browser.Rig) -> (texts: [String], codes: [String]) {
        let texts = rig.seed(3, column: "text", prefix: "t")
        let codes = rig.seed(2, column: "code", prefix: "c", from: 10)
        rig.open()
        return (texts, codes)
    }

    /// Long enough to outlast one throttle, which is 80 ms.
    private static func passAThrottle(_ rig: Browser.Rig) {
        Browser.pump(0.12)
        rig.model.settle()
    }

    private static func row(_ column: String, kind: LuskoClipKind = .text, pinned: Bool = false, label: String? = nil, rich: Bool = false) -> LuskoClipRow {
        LuskoClipRow(id: "r", kind: kind, column: column, preview: "x", lastCopiedAt: Browser.base, pinnedAt: pinned ? Browser.base : nil, inHistory: true, inUpstream: false, hasRich: rich,
                     copyCount: 1, pinLabel: label)
    }

    // MARK: RM25: nothing is read until a person asks

    private static func plainHoverFetchesNothing(_ suite: TestSuite) {
        Browser.withRig { rig in
            let rows = openPanel(rig)
            let model = rig.model
            let selected = model.current
            for id in rows.texts { model.pointerOver(id, in: .text) }
            passAThrottle(rig)
            model.pointerOver(rows.codes[0], in: .code)
            passAThrottle(rig)
            suite.expect(model.previewTarget == nil, "the pointer alone never makes a target")
            suite.expect(model.previewFetches == 0, "and reads nothing, got \(model.previewFetches)")
            suite.expect(model.preview == nil, "so no body is held")
            suite.expect(model.current == selected, "and the selection has not moved")
            model.optionChanged(held: true)
            model.settle()
            suite.expect(model.previewFetches == 1, "the same row with ⌥ held reads once, got \(model.previewFetches)")
            suite.expect(model.preview?.body == "c 10", "the body of the row under the pointer, got \(String(describing: model.preview?.body))")
        }
    }

    private static func optionHoverLeavesTheSelectionAlone(_ suite: TestSuite) {
        Browser.withRig { rig in
            let rows = openPanel(rig)
            let model = rig.model
            let selected = model.current
            model.optionChanged(held: true)
            model.pointerOver(rows.texts[1], in: .text)
            model.settle()
            suite.expect(model.previewTarget == LuskoClipPreviewTarget(id: rows.texts[1], column: .text, trigger: .hover), "⌥ over a row makes it the target, got \(String(describing: model.previewTarget))")
            suite.expect(model.preview?.body == "t 1", "and shows its body")
            suite.expect(model.current == selected && model.focusedColumn == .history, "while the selection and the focus stay where they were")
            model.optionChanged(held: false)
            suite.expect(model.previewTarget == nil, "letting go of ⌥ closes the card at once")
            model.settle()
            suite.expect(model.preview == nil && model.richPreview == nil, "and lets go of what it held")
        }
    }

    private static func hoverIsThrottled(_ suite: TestSuite) {
        Browser.withRig { rig in
            let rows = openPanel(rig)
            let model = rig.model
            model.optionChanged(held: true)
            model.pointerOver(rows.texts[0], in: .text)
            suite.expect(model.previewFetches == 1, "the first row answers at once, got \(model.previewFetches)")
            model.pointerOver(rows.texts[1], in: .text)
            model.pointerOver(rows.texts[2], in: .text)
            suite.expect(model.previewFetches == 1, "rows crossed inside 80 ms read nothing, got \(model.previewFetches)")
            passAThrottle(rig)
            suite.expect(model.previewFetches == 2, "the row it stopped on is read when the 80 ms are up, got \(model.previewFetches)")
            suite.expect(model.previewTarget?.id == rows.texts[2] && model.preview?.body == "t 2", "and that is the one shown, got \(String(describing: model.preview?.body))")
        }
    }

    private static func crossingToAnotherListKeepsTheCard(_ suite: TestSuite) {
        Browser.withRig { rig in
            let rows = openPanel(rig)
            let model = rig.model
            model.optionChanged(held: true)
            model.pointerOver(rows.texts[0], in: .text)
            passAThrottle(rig)
            model.pointerOver(nil, in: .text)
            suite.expect(model.previewTarget?.id == rows.texts[0], "leaving a row keeps the card for one throttle")
            model.pointerOver(rows.codes[0], in: .code)
            model.pointerOver(nil, in: .text)
            suite.expect(model.hover.over?.id == rows.codes[0], "a list saying the pointer left does not undo the list it reached")
            passAThrottle(rig)
            suite.expect(model.previewTarget == LuskoClipPreviewTarget(id: rows.codes[0], column: .code, trigger: .hover), "so the card goes to the next row, got \(String(describing: model.previewTarget))")
            model.pointerOver(nil, in: .code)
            passAThrottle(rig)
            passAThrottle(rig)
            suite.expect(model.previewTarget == nil, "and closes when the pointer stays away")
        }
    }

    // MARK: Space

    private static func spaceCardFollowsTheSelection(_ suite: TestSuite) {
        Browser.withRig { rig in
            let rows = openPanel(rig)
            let model = rig.model
            model.perform(.preview)
            suite.expect(model.previewTarget == nil, "Space does nothing until an arrow key has shown the selection")
            model.perform(.move(1))
            let first = model.current ?? ""
            model.perform(.preview)
            model.settle()
            suite.expect(model.previewTarget == LuskoClipPreviewTarget(id: first, column: .history, trigger: .keyboard), "then it opens the card on the selected row, got \(String(describing: model.previewTarget))")
            model.perform(.move(1))
            model.settle()
            let next = model.current ?? ""
            suite.expect(next != first && model.previewTarget?.id == next && model.preview?.row.id == next, "the card follows the arrow keys")
            model.optionChanged(held: true)
            model.pointerOver(rows.texts[0], in: .text)
            passAThrottle(rig)
            suite.expect(model.previewTarget?.id == next, "and ⌥ over another row does not take it over")
            model.optionChanged(held: false)
            suite.expect(model.previewTarget?.trigger == .keyboard, "nor does letting go of ⌥ close it")
            suite.expect(model.escape() && model.previewTarget == nil, "Esc closes the card first")
            suite.expect(rig.host.closed == 0, "and leaves the panel open")
            model.perform(.preview)
            model.perform(.preview)
            suite.expect(model.previewTarget == nil, "Space twice closes it too")
        }
    }

    /// Pinned, Esc with a card open closes the card and leaves the panel; the next Esc closes the panel.
    private static func escapeClosesTheCardThenThePinnedPanel(_ suite: TestSuite) {
        Browser.withRig { rig in
            let rows = openPanel(rig)
            let model = rig.model
            rig.host.keepsPanelOpen = true
            model.pointerOver(rows.codes[1], in: .code)
            model.perform(.preview)
            model.settle()
            suite.expect(model.previewTarget?.trigger == .keyboard, "hover and Space open the card")
            model.perform(.escape)
            suite.expect(model.previewTarget == nil && rig.host.closed == 0, "Esc closes the card and not the panel, got \(rig.host.closed) closes")
            model.perform(.escape)
            suite.expect(rig.host.closed == 1, "Esc with no card closes the panel, got \(rig.host.closed) closes")
            model.pointerOver(rows.codes[1], in: .code)
            model.perform(.preview)
            model.perform(.preview)
            suite.expect(model.previewTarget == nil, "hover and a second Space close the card")
        }
    }

    private static func spacePreviewsTheHoveredOrClickedRow(_ suite: TestSuite) {
        let space = LuskoClipKeyPress(keyCode: UInt16(kVK_Space), modifiers: [], key: " ")
        suite.expect(LuskoClipKeys.command(space, LuskoClipKeys.Context()) == nil, "Space over no row and with no visible selection is not a preview chord")
        suite.expect(LuskoClipKeys.command(space, LuskoClipKeys.Context(pointerIsOverRow: true)) == .preview, "Space with the pointer over a row is the preview chord")
        Browser.withRig { rig in
            let rows = openPanel(rig)
            let model = rig.model
            model.pointerOver(rows.codes[1], in: .code)
            model.perform(.preview)
            model.settle()
            suite.expect(model.current == rows.codes[1] && model.focusedColumn == .code, "Space takes the hovered row as the selection, got \(String(describing: model.current))")
            suite.expect(model.previewTarget == LuskoClipPreviewTarget(id: rows.codes[1], column: .code, trigger: .keyboard), "and opens its card, got \(String(describing: model.previewTarget))")
            model.perform(.preview)
            suite.expect(model.previewTarget == nil, "Space again closes it")
        }
        Browser.withRig { rig in
            let rows = openPanel(rig)
            let model = rig.model
            model.pointer(.paste, on: rows.texts[1], in: .text)
            model.perform(.preview)
            model.settle()
            suite.expect(model.previewTarget?.id == rows.texts[1] && model.previewTarget?.trigger == .keyboard, "Space after a click previews the clicked row, got \(String(describing: model.previewTarget))")
        }
    }

    /// solar.io, 2026-11-15, on build 3942: Space kept previewing the first row after one Space, and a card could not be closed once the pointer left the rows.
    private static func spaceFollowsTheLatestInput(_ suite: TestSuite) {
        let space = LuskoClipKeyPress(keyCode: UInt16(kVK_Space), modifiers: [], key: " ")
        suite.expect(LuskoClipKeys.command(space, LuskoClipKeys.Context(cardIsOpen: true)) == .preview, "Space with a card open is the preview chord wherever the pointer is")
        Browser.withRig { rig in
            let rows = openPanel(rig)
            let model = rig.model
            model.pointerOver(rows.texts[0], in: .text)
            model.perform(.preview)
            model.settle()
            suite.expect(model.previewTarget?.id == rows.texts[0], "hover A and Space previews A, got \(String(describing: model.previewTarget?.id))")
            model.perform(.preview)
            model.pointerOver(rows.texts[2], in: .text)
            model.perform(.preview)
            model.settle()
            suite.expect(model.previewTarget?.id == rows.texts[2] && model.current == rows.texts[2], "then hover C and Space previews C, not the old selection, got \(String(describing: model.previewTarget?.id))")
            model.pointerOver(nil, in: .text)
            model.perform(.preview)
            suite.expect(model.previewTarget == nil, "Space closes the card with the pointer off every row")
        }
        Browser.withRig { rig in
            let rows = openPanel(rig)
            let model = rig.model
            model.move(1)
            let moved = model.current
            guard let other = rows.texts.first(where: { $0 != moved }) else { suite.expect(false, "no second row"); return }
            model.pointerOver(other, in: .text)
            model.perform(.preview)
            model.settle()
            suite.expect(model.previewTarget?.id == other, "an arrow key and then the pointer: the pointer's row, got \(String(describing: model.previewTarget?.id))")
            model.perform(.preview)
            model.move(1)
            let keyed = model.current
            model.pointerOver(rows.texts.first(where: { $0 != keyed }), in: .text)
            model.move(1)
            let last = model.current
            model.perform(.preview)
            model.settle()
            suite.expect(model.previewTarget?.id == last && last != nil, "the pointer and then an arrow key: the selection, got \(String(describing: model.previewTarget?.id))")
        }
    }

    private static func cardParsesRichOnlyWhenAsked(_ suite: TestSuite) {
        Browser.withRig { rig in
            let text = "rich needle"
            guard let id = try? rig.store.upsert(Browser.item(text, at: 40, column: "text")).id,
                  let rtf = try? NSAttributedString(string: text, attributes: [.font: NSFont.boldSystemFont(ofSize: 20)]).data(from: NSRange(location: 0, length: 11), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]) else {
                suite.expect(false, "the fixture did not build")
                return
            }
            _ = try? rig.store.attachRich(itemID: id, rtf: rtf, html: nil, contentHash: LuskoClipStore.contentHash(text: text))
            rig.open()
            rig.model.pointerOver(id, in: .text)
            rig.model.settle()
            suite.expect(rig.model.richPreview == nil && rig.model.previewFetches == 0, "a plain hover parses no RTF")
            rig.model.optionChanged(held: true)
            rig.model.settle()
            guard case .formatted(let parsed)? = rig.model.richPreview else {
                suite.expect(false, "⌥ should hand the card the parsed text, got \(String(describing: rig.model.richPreview))")
                return
            }
            suite.expect(parsed.string.hasPrefix(text), "and the card gets it formatted, got \(parsed.string)")
        }
    }

    private static func aFormHoldsBackTheCard(_ suite: TestSuite) {
        Browser.withRig { rig in
            let rows = openPanel(rig)
            let model = rig.model
            model.beginNewCollection()
            model.optionChanged(held: true)
            model.pointerOver(rows.texts[0], in: .text)
            model.settle()
            suite.expect(model.previewTarget == nil && model.previewFetches == 0, "nothing opens over a form")
            model.editor = nil
            model.pointerOver(rows.texts[1], in: .text)
            model.settle()
            suite.expect(model.previewTarget?.id == rows.texts[1], "and it works again once the form is gone")
        }
    }

    // MARK: The item menu

    private static func menuCoversThePane(_ suite: TestSuite) {
        typealias Menu = LuskoClipItemMenu
        var facts = Menu.Facts(row: row("text"))
        suite.expect(Menu.entries(facts) == [.paste, .copy, .preview, .separator, .pin, .addToCollection, .moveToColumn, .separator, .delete], "a plain row has no second paste, got \(Menu.entries(facts))")
        facts.row = row("text", rich: true)
        facts.aiOffered = true
        suite.expect(Menu.entries(facts) == [.paste, .pastePlain, .copy, .preview, .separator, .pin, .addToCollection, .moveToColumn, .suggest, .neverSendToAI(on: false), .separator, .delete],
                     "a formatted row has the pane's Plain text, and with AI on its Never send, got \(Menu.entries(facts))")
        facts.aiNever = true
        facts.proposal = LuskoClipProposalMark(id: "p1", name: "Invoices")
        suite.expect(Menu.entries(facts).contains(.neverSendToAI(on: true)), "the check mark follows the flag")
        suite.expect(Menu.entries(facts).contains(.acceptProposal(id: "p1", name: "Invoices")) && Menu.entries(facts).contains(.dismissProposal(id: "p1")), "a proposal can be answered from the row")
        facts = Menu.Facts(row: row("link"), cleaning: true)
        suite.expect(Menu.entries(facts).contains(.pasteOriginal), "a cleaned link's other version is the original")
        facts.cleaning = false
        suite.expect(!Menu.entries(facts).contains(.pasteOriginal), "with cleaning off there is no other version")
        facts = Menu.Facts(row: row("text", pinned: true))
        suite.expect(Menu.entries(facts).contains(.unpin) && Menu.entries(facts).contains(.addLabel) && !Menu.entries(facts).contains(.pin), "a pin offers Unpin and Add Label")
        facts.row = row("text", pinned: true, label: "WORK")
        suite.expect(Menu.entries(facts).contains(.editLabel), "a labelled pin offers Edit Label")
        facts = Menu.Facts(row: row("text"), inCollection: true)
        suite.expect(Menu.entries(facts).suffix(2) == [.separator, .removeFromCollection] && Menu.entries(facts).contains(.edit), "inside a collection Delete means Remove, and the row can be edited")
        facts = Menu.Facts(row: row("media", kind: .image), aiOffered: true)
        suite.expect(!Menu.entries(facts).contains(.neverSendToAI(on: false)), "an image is never sent, so it has no such switch")
        facts = Menu.Facts(row: row("text"), batchCount: 3, proposal: LuskoClipProposalMark(id: "p1", name: "Invoices"))
        suite.expect(Menu.entries(facts) == [.pasteBatch(3), .copy, .separator, .pin, .addToCollection, .moveToColumn, .separator, .delete],
                     "a batch keeps the pane's selection actions and nothing about one row, got \(Menu.entries(facts))")
    }

    private static func proposalMarkCarriesItsID(_ suite: TestSuite) {
        Browser.withRig { rig in
            let rows = openPanel(rig)
            let accepted = (try? rig.store.recordProposal(itemID: rows.texts[0], collectionID: nil, newName: "Travel", confidence: 0.9, reason: nil, model: "m", status: .pending)) ?? nil
            let dismissed = (try? rig.store.recordProposal(itemID: rows.texts[1], collectionID: nil, newName: "Food", confidence: 0.9, reason: nil, model: "m", status: .pending)) ?? nil
            rig.model.reload()
            rig.model.settle()
            let pager = rig.model.pager(for: .text)
            guard let accepted, let dismissed else {
                suite.expect(false, "the fixture did not build")
                return
            }
            suite.expect(pager.proposalMarks[rows.texts[0]] == LuskoClipProposalMark(id: accepted, name: "Travel"), "a mark says which proposal it is, got \(String(describing: pager.proposalMarks[rows.texts[0]]))")
            let queue = LuskoClipReviewQueue(store: rig.store, queue: rig.queue) { rig.model.reload() }
            queue.accept(accepted)
            queue.dismiss(dismissed)
            rig.model.settle()
            rig.model.settle()
            suite.expect(pager.proposalMarks.isEmpty, "answered, both marks go, got \(pager.proposalMarks)")
            suite.expect(rig.model.collections.map(\.name) == ["Travel"], "Accept filed the row, and Dismiss made nothing, got \(rig.model.collections.map(\.name))")
            suite.expect(rig.store.proposal(id: dismissed)?.status == .dismissed, "and Dismiss is on the record")
        }
    }

    private static func neverFlagIsReadWithoutTheBody(_ suite: TestSuite) {
        Browser.withRig { rig in
            let rows = openPanel(rig)
            let id = rows.texts[0]
            suite.expect(!rig.model.aiNever(id), "off to begin with")
            rig.model.setAINever(id, true)
            rig.model.settle()
            suite.expect(rig.model.aiNever(id) && rig.store.item(id: id)?.aiNever == true, "the menu's switch reaches the store")
            suite.expect(rig.model.previewFetches == 0 && rig.model.preview == nil, "and neither reading nor setting it fetched the body")
            suite.expect(!rig.model.aiNever("no such row"), "a row that has gone reads as off")
        }
    }

    // MARK: ⌥

    private static func optionAloneAsksForTheCard(_ suite: TestSuite) {
        suite.expect(LuskoClipHover.optionAlone(.option) && LuskoClipHover.optionAlone([.option, .numericPad]), "⌥ alone asks for the card")
        suite.expect(!LuskoClipHover.optionAlone([.option, .command]) && !LuskoClipHover.optionAlone([.option, .shift]) && !LuskoClipHover.optionAlone([]), "⌥ in a chord does not")
    }

    // MARK: Where and how big

    private static func cardGoesOnTheSideWithRoom(_ suite: TestSuite) {
        typealias Place = LuskoClipPreviewPlacement
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let size = CGSize(width: 340, height: 400)
        func frame(_ row: CGRect, on screen: CGRect = screen) -> CGRect { Place.frame(size: size, row: row, screen: screen) }
        suite.expect(frame(CGRect(x: 100, y: 300, width: 300, height: 50)) == CGRect(x: 408, y: 125, width: 340, height: 400), "room on the right: beside the row, 8 away, centred on it")
        suite.expect(frame(CGRect(x: 1100, y: 300, width: 300, height: 50)).minX == 752, "none on the right: on the left, ending 8 from the row")
        suite.expect(frame(CGRect(x: 100, y: 870, width: 300, height: 20)).minY == 492, "the top of the screen stops it, 8 in")
        suite.expect(frame(CGRect(x: 100, y: 10, width: 300, height: 20)).minY == 8, "and so does the bottom")
        let narrow = CGRect(x: 0, y: 0, width: 500, height: 900)
        suite.expect(frame(CGRect(x: 100, y: 300, width: 300, height: 50), on: narrow).minX == 152, "room on neither side: it stays on the screen")
        let left = CGRect(x: -1440, y: 0, width: 1440, height: 900)
        suite.expect(frame(CGRect(x: -200, y: 300, width: 100, height: 50), on: left).minX == -548, "a display left of the main one has negative positions")
    }

    private static func cardFitsItsPicture(_ suite: TestSuite) {
        typealias Metrics = LuskoClipPreviewMetrics
        suite.expect(Metrics.picture(width: 1600, height: 1000) == CGSize(width: 396, height: 248), "a wide picture takes the card's whole width, got \(Metrics.picture(width: 1600, height: 1000))")
        suite.expect(Metrics.picture(width: 1000, height: 2000) == CGSize(width: 150, height: 300), "a tall one stops at 300 high")
        suite.expect(Metrics.picture(width: 32, height: 32) == CGSize(width: 64, height: 64), "a small one is doubled at most")
        suite.expect(Metrics.cardWidth(contentWidth: 150) == 300 && Metrics.cardWidth(contentWidth: 396) == 420 && Metrics.cardWidth(contentWidth: 800) == 420, "a card is 300 to 420 wide")
        suite.expect(Metrics.cardWidth(textCharacters: 10, code: false) == 360, "a short text is the middle width")
        suite.expect(Metrics.cardWidth(textCharacters: 240, code: false) == 420 && Metrics.cardWidth(textCharacters: 10, code: true) == 420, "a long text and any code take the widest")
    }
}
