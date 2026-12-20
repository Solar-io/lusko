// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-F. The float's state machine (docs/lusko/WPF-FLOAT.md §4.4).
//
// PURE and TEST-LINKED. The contract of the renderer is that NO state draws a
// live-looking picture it cannot back up, so only `.live` is "live-looking".
// Two states exist because the first draft's assumptions were falsified:
//
//   * `.protected` — DRM content is blanked by the compositor; the signal is
//     `kCMSampleAttachmentKey_ProtectedContent` on the frame, not frame status.
//   * `.offSpace`  — a window on an inactive Space is not composited. Frames
//     keep arriving tagged `.complete`, so a frame must NEVER move a float out
//     of `.offSpace`; only the window list (`spaceReturned`) does.

import Foundation

enum LuskoFloatMode: String, Codable, CaseIterable, Sendable {
    case live
    case frozen
}

enum LuskoFloatState: String, Equatable, Sendable, CaseIterable {
    case resolving
    case live
    case frozen
    case `protected`
    case offSpace
    case permissionRequired
    case sourceGone
    case sourceMinimized
    case suspended
    case unresolved

    /// The one state whose picture may be drawn without a qualifier.
    var looksLive: Bool { self == .live }

    /// States in which a stream has no reason to exist.
    var needsStream: Bool {
        switch self {
        case .resolving, .live, .offSpace, .suspended, .protected: return true
        case .frozen, .permissionRequired, .sourceGone, .sourceMinimized, .unresolved: return false
        }
    }
}

enum LuskoFloatEvent: Equatable, Sendable {
    case permissionDenied
    case permissionGranted
    /// The source window was found. `mode` says what to do with it.
    case sourceResolved(LuskoFloatMode)
    case resolveFailed
    /// A frame arrived. `protectedContent` is the ProtectedContent attachment.
    case frame(protectedContent: Bool)
    /// A still was captured (frozen mode, or Refresh).
    case stillCaptured
    case userFroze
    case userResumed
    case sourceClosed
    case sourceMinimized
    case sourceRestored
    /// The window list says the window left / returned to the active Space.
    case leftActiveSpace
    case spaceReturned
    case streamStopped
    case streamResumed
}

extension LuskoFloatState {
    /// The transition function. Unlisted pairs leave the state unchanged, which
    /// is deliberate: an event that does not apply must not move a float.
    func advance(_ event: LuskoFloatEvent) -> LuskoFloatState {
        // A frozen float holds a picture the user asked for. It needs no stream,
        // so source events do not touch it; only the user (resume) or a refresh
        // moves it.
        if self == .frozen {
            switch event {
            case .userResumed: return .resolving
            case .permissionDenied, .permissionGranted, .sourceResolved(.live): return self
            case .sourceResolved(.frozen), .stillCaptured: return .frozen
            default: return self
            }
        }

        switch event {
        case .permissionDenied:
            return .permissionRequired
        case .permissionGranted:
            return self == .permissionRequired ? .resolving : self
        case .userFroze:
            return self == .permissionRequired || self == .unresolved ? self : .frozen
        case .stillCaptured:
            return self == .permissionRequired || self == .unresolved ? self : .frozen
        case .resolveFailed:
            return .unresolved
        case .sourceResolved(let mode):
            guard self == .resolving || self == .unresolved else { return self }
            return mode == .frozen ? .frozen : .resolving
        case .userResumed:
            return self
        case .sourceClosed:
            return self == .unresolved || self == .permissionRequired ? self : .sourceGone
        case .sourceMinimized:
            switch self {
            case .live, .offSpace, .suspended, .protected, .resolving: return .sourceMinimized
            default: return self
            }
        case .sourceRestored:
            return self == .sourceMinimized ? .resolving : self
        case .leftActiveSpace:
            switch self {
            case .live, .protected, .resolving, .suspended: return .offSpace
            default: return self
            }
        case .spaceReturned:
            return self == .offSpace ? .resolving : self
        case .streamStopped:
            switch self {
            case .live, .protected, .resolving: return .suspended
            default: return self
            }
        case .streamResumed:
            return self == .suspended ? .resolving : self
        case .frame(let protectedContent):
            switch self {
            case .resolving, .live:
                return protectedContent ? .protected : .live
            case .protected:
                return protectedContent ? .protected : .live
            // Frames keep arriving while a window is off its Space, tagged
            // complete. They prove nothing; the window list is the only authority.
            case .offSpace, .suspended, .sourceGone, .sourceMinimized,
                 .permissionRequired, .unresolved, .frozen:
                return self
            }
        }
    }
}
