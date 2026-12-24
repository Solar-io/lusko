// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-4 (docs/lusko/WPW-WRITER.md §4.1). APP-ONLY. The system half of the Accessibility layer: it
// answers `LuskoWriterAXBackend` from `AXUIElement` and types key plans through the snippet typing routine.
// WHICH attributes may be asked is decided in `LuskoWriterAXPolicy` (pure, tested), and `LuskoWriterAX` refuses
// everything else before this file is reached. This file therefore has no opinion about attribute names and never
// mentions a role.

import AppKit
import ApplicationServices
import Carbon.HIToolbox

final class LuskoWriterSystemAXBackend: LuskoWriterAXBackend {
    private func element(for target: LuskoWriterAXTarget, timeout: TimeInterval) -> AXUIElement? {
        guard timeout > 0 else { return nil }
        let element: AXUIElement
        switch target {
        case .application(let pid):
            // Not for this process: Strike answers from its own main thread, so asking itself only waits out
            // the timeout.
            guard pid != ProcessInfo.processInfo.processIdentifier else { return nil }
            element = AXUIElementCreateApplication(pid)
        case .element(let object):
            guard CFGetTypeID(object) == AXUIElementGetTypeID() else { return nil }
            element = object as! AXUIElement
        }
        // A timeout bounds only the element it is set on, and a zero one means "system default, seconds".
        AXUIElementSetMessagingTimeout(element, Float(timeout))
        return element
    }

    func copy(attribute: String, of target: LuskoWriterAXTarget, timeout: TimeInterval) -> LuskoWriterAXValue? {
        guard AXIsProcessTrusted(), let element = element(for: target, timeout: timeout) else { return nil }
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &raw) == .success, let raw else { return nil }
        return Self.convert(raw)
    }

    func copy(parameterized attribute: String, range: NSRange, of target: LuskoWriterAXTarget,
              timeout: TimeInterval) -> LuskoWriterAXValue? {
        guard AXIsProcessTrusted(), let element = element(for: target, timeout: timeout) else { return nil }
        var cfRange = CFRange(location: range.location, length: range.length)
        guard let parameter = AXValueCreate(.cfRange, &cfRange) else { return nil }
        var raw: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(element, attribute as CFString, parameter, &raw) == .success,
              let raw else { return nil }
        return Self.convert(raw)
    }

    func answer(parameterized attribute: String, range: NSRange, of target: LuskoWriterAXTarget,
                timeout: TimeInterval) -> LuskoWriterAXRangeAnswer {
        guard AXIsProcessTrusted(), let element = element(for: target, timeout: timeout) else { return .unanswered }
        var cfRange = CFRange(location: range.location, length: range.length)
        guard let parameter = AXValueCreate(.cfRange, &cfRange) else { return .unanswered }
        var raw: CFTypeRef?
        let error = AXUIElementCopyParameterizedAttributeValue(element, attribute as CFString, parameter, &raw)
        if error == .cannotComplete { return .unanswered }
        guard error == .success, let text = raw as? String else { return .refused }
        return .text(text)
    }

    func copy(parameterized attribute: String, index: Int, of target: LuskoWriterAXTarget,
              timeout: TimeInterval) -> LuskoWriterAXValue? {
        guard AXIsProcessTrusted(), let element = element(for: target, timeout: timeout) else { return nil }
        var raw: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(element, attribute as CFString, index as CFNumber, &raw) == .success,
              let raw else { return nil }
        return Self.convert(raw)
    }

    func set(attribute: String, to value: LuskoWriterAXValue, of target: LuskoWriterAXTarget,
             timeout: TimeInterval) -> Bool {
        guard AXIsProcessTrusted(), let element = element(for: target, timeout: timeout) else { return false }
        let raw: CFTypeRef
        switch value {
        case .string(let text):
            raw = text as CFString
        case .range(let location, let length):
            var cfRange = CFRange(location: location, length: length)
            guard let made = AXValueCreate(.cfRange, &cfRange) else { return false }
            raw = made
        case .integer(let number):
            raw = number as CFNumber
        case .element, .rect, .point, .size:
            return false
        }
        return AXUIElementSetAttributeValue(element, attribute as CFString, raw) == .success
    }

    func copyMarker(attribute: String, of target: LuskoWriterAXTarget, timeout: TimeInterval) -> AnyObject? {
        guard AXIsProcessTrusted(), let element = element(for: target, timeout: timeout) else { return nil }
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &raw) == .success, let raw else { return nil }
        return raw as AnyObject
    }

    func copy(parameterized attribute: String, marker: AnyObject, of target: LuskoWriterAXTarget, timeout: TimeInterval) -> LuskoWriterAXValue? {
        guard AXIsProcessTrusted(), let element = element(for: target, timeout: timeout) else { return nil }
        var raw: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(element, attribute as CFString, marker as CFTypeRef, &raw) == .success,
              let raw else { return nil }
        return Self.convert(raw)
    }

    private static func convert(_ raw: CFTypeRef) -> LuskoWriterAXValue? {
        switch CFGetTypeID(raw) {
        case CFStringGetTypeID():
            return (raw as? String).map(LuskoWriterAXValue.string)
        case CFNumberGetTypeID():
            return (raw as? Int).map(LuskoWriterAXValue.integer)
        case AXUIElementGetTypeID():
            return .element(raw as AnyObject)
        case AXValueGetTypeID():
            let value = raw as! AXValue
            switch AXValueGetType(value) {
            case .cgRect:
                var rect = CGRect.zero
                guard AXValueGetValue(value, .cgRect, &rect) else { return nil }
                return .rect(rect)
            case .cgPoint:
                var point = CGPoint.zero
                guard AXValueGetValue(value, .cgPoint, &point) else { return nil }
                return .point(point)
            case .cgSize:
                var size = CGSize.zero
                guard AXValueGetValue(value, .cgSize, &size) else { return nil }
                return .size(size)
            default: break
            }
            var range = CFRange()
            guard AXValueGetValue(value, .cfRange, &range) else { return nil }
            return .range(location: range.location, length: range.length)
        default:
            return nil
        }
    }
}

/// Types a key plan with the routine Text Snippets uses: backspaces, then the text in 20-unit chunks, every key
/// stamped with the snippet marker (so upstream's snippet tap ignores it). `TextSnippetService.postExpansion`
/// also trims the delete count when the field shows an inline completion selection.
final class LuskoWriterSystemKeyPoster: LuskoWriterKeyPoster {
    /// Called on the main thread right before the first key goes out, so the tap knows the posted keys that
    /// follow are Strike's own.
    var willPost: (() -> Void)?
    /// Called right after `willPost` with the number of key-downs the plan will post, so a hold or write can wait for the
    /// tap to see them all before it lets a real key through (I-K).
    var willPostKeys: ((Int) -> Void)?

    func post(_ plan: LuskoWriterKeyPlan) -> Bool {
        let send = { [self] () -> Bool in
            willPost?()
            // A text that needs the clipboard is pasted: its backspaces, then one Cmd-V.
            willPostKeys?(TextSnippetSupport.requiresPaste(plan.insert) ? plan.deleteCount + 1 : plan.keyDownCount)
            return TextSnippetService.postExpansion(deleteCount: plan.deleteCount,
                                                    typedTrigger: plan.removed,
                                                    text: plan.insert,
                                                    trailingKeyCode: nil,
                                                    trailingFlags: [])
        }
        return Thread.isMainThread ? send() : DispatchQueue.main.sync(execute: send)
    }

    /// One Cmd+Down, posted like the plan's own keys (counted for the hold, inside the self-post window), so it queues behind them.
    func postCaretToEnd() -> Bool {
        let send = { [self] () -> Bool in
            willPost?()
            willPostKeys?(1)
            return TextSnippetService.postExpansion(deleteCount: 0, typedTrigger: "", text: "",
                                                    trailingKeyCode: CGKeyCode(kVK_DownArrow), trailingFlags: .maskCommand)
        }
        return Thread.isMainThread ? send() : DispatchQueue.main.sync(execute: send)
    }

    /// `count` Right arrows, posted like the plan's own keys (counted for the hold, inside the self-post window), so they queue behind them.
    func postCaretRight(count: Int) -> Bool {
        guard count > 0 else { return true }
        let send = { [self] () -> Bool in
            willPost?()
            willPostKeys?(count)
            var all = true
            for _ in 0..<count {
                all = TextSnippetService.postExpansion(deleteCount: 0, typedTrigger: "", text: "",
                                                       trailingKeyCode: CGKeyCode(kVK_RightArrow), trailingFlags: []) && all
            }
            return all
        }
        return Thread.isMainThread ? send() : DispatchQueue.main.sync(execute: send)
    }
}
