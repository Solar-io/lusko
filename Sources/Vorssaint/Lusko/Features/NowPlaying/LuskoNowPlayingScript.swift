// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// How Now Playing talks to a player: Apple events, one property or command at a time, through a port a test can fake.
//
// The commands, the position and the shuffle switch come from the installed app's own dictionary, read by the code the
// Dynamic Island already uses (`NotchMusicAutomationCapabilities`). The rest are the four-character codes both
// dictionaries declare (Music 1.7.2 and Spotify 1.3.9, read 2026-12-22). A property that does not answer is nil and its
// control disappears; nothing here is an error to show.
//
// An event is addressed to a running process, never to an app by name, so it cannot open a player that is closed.
// TEST-LINKED.

import Foundation

/// A value as a player sent it.
enum LuskoNowPlayingValue: Equatable {
    case text(String), number(Double), flag(Bool), code(UInt32), data(Data)
}

struct LuskoNowPlayingProperty: Equatable {
    /// What the property belongs to: the app, its current track, or the current track's first cover.
    enum Owner: Equatable { case application, track, cover }

    let owner: Owner
    let code: UInt32

    init(_ owner: Owner, _ code: UInt32) {
        self.owner = owner
        self.code = code
    }

    private init(_ owner: Owner, named code: String) { self.init(owner, LuskoNowPlayingCode.make(code)) }

    static let playerState = LuskoNowPlayingProperty(.application, named: "pPlS")
    static let title = LuskoNowPlayingProperty(.track, named: "pnam")
    static let artist = LuskoNowPlayingProperty(.track, named: "pArt")
    static let album = LuskoNowPlayingProperty(.track, named: "pAlb")
    static let duration = LuskoNowPlayingProperty(.track, named: "pDur")
    /// Spotify's address of the cover.
    static let coverAddress = LuskoNowPlayingProperty(.track, named: "aUrl")
    /// Apple Music's cover, as the file it was added as, and as a picture.
    static let coverRaw = LuskoNowPlayingProperty(.cover, named: "pRaw")
    static let coverPicture = LuskoNowPlayingProperty(.cover, named: "pPCT")

    static func trackID(_ app: LuskoNowPlayingApp) -> LuskoNowPlayingProperty {
        LuskoNowPlayingProperty(.track, named: app == .music ? "pPIS" : "ID  ")
    }

    /// Apple Music: off, one or all. Spotify: on or off.
    static func repeats(_ app: LuskoNowPlayingApp) -> LuskoNowPlayingProperty {
        LuskoNowPlayingProperty(.application, named: app == .music ? "pRpt" : "pRep")
    }
}

enum LuskoNowPlayingCode {
    static func make(_ text: String) -> UInt32 { text.utf8.prefix(4).reduce(0) { $0 << 8 | UInt32($1) } }

    static let playing = make("kPSP"), paused = make("kPSp"), stopped = make("kPSS")
    static let forwarding = make("kPSF"), rewinding = make("kPSR")
    static let repeatOff = make("kRpO"), repeatOne = make("kRp1"), repeatAll = make("kAll")
}

enum LuskoNowPlayingRequest: Equatable {
    case get(LuskoNowPlayingProperty)
    case set(LuskoNowPlayingProperty, LuskoNowPlayingValue)
    case command(NotchMusicAutomationCapabilities.Event)
}

enum LuskoNowPlayingReply: Equatable {
    /// The event was answered. Nil is an answer without a value, as for a command or a missing value.
    case answered(LuskoNowPlayingValue?)
    case failed(Int)

    var value: LuskoNowPlayingValue? {
        if case .answered(let value) = self { return value }
        return nil
    }

    /// Failures that will repeat for every other question: the player is gone, hangs, or macOS refuses.
    var endsTheReading: Bool {
        guard case .failed(let code) = self else { return false }
        return [-1743, -1744, -1712, -609, -600].contains(code)
    }
}

/// The boundary to the real players. The app's is `LuskoNowPlayingLivePort`; a test hands in a fake one.
protocol LuskoNowPlayingPort: Sendable {
    func isInstalled(_ app: LuskoNowPlayingApp) -> Bool
    func isRunning(_ app: LuskoNowPlayingApp) -> Bool
    /// Never shows macOS's question.
    func access(to app: LuskoNowPlayingApp) -> LuskoNowPlayingAccess
    func capabilities(of app: LuskoNowPlayingApp) -> NotchMusicAutomationCapabilities?
    func send(_ request: LuskoNowPlayingRequest, to app: LuskoNowPlayingApp) -> LuskoNowPlayingReply
}

/// What a player says about itself in its change notification. It arrives without any permission, and it still names
/// the song when Apple Music streams one that is not in the library and its scripting does not.
struct LuskoNowPlayingAnnouncement: Equatable {
    let playback: LuskoNowPlayingPlayback
    let track: LuskoNowPlayingTrack?

    init?(app: LuskoNowPlayingApp, info: [AnyHashable: Any]) {
        switch (info["Player State"] as? String)?.lowercased() {
        case "playing": playback = .playing
        case "paused": playback = .paused
        case "stopped": playback = .stopped
        default: return nil
        }
        func text(_ key: String) -> String? { LuskoNowPlayingEngine.clean(info[key] as? String) }
        guard let title = text("Name") else { track = nil; return }
        // Both players give the length in thousandths here.
        let length = (info[app == .music ? "Total Time" : "Duration"] as? NSNumber)?.doubleValue
        let artist = text("Artist"), album = text("Album")
        track = LuskoNowPlayingTrack(
            id: text("Track ID") ?? LuskoNowPlayingEngine.wordsID(title, artist, album), title: title, artist: artist,
            album: album, duration: length.flatMap { $0 > 0 ? $0 / 1000 : nil }, coverAddress: nil)
    }
}

enum LuskoNowPlayingCommand: Equatable {
    case playPause, next, previous
    case seek(Double)
    case shuffle(Bool)
    case repeats(LuskoNowPlayingRepeat)
}

/// Reads and controls a player through a port. It never sends anything to a player that is not running, or that macOS
/// has not allowed.
struct LuskoNowPlayingEngine: Sendable {
    let port: any LuskoNowPlayingPort

    func status(of app: LuskoNowPlayingApp, announcement: LuskoNowPlayingAnnouncement? = nil,
                now: () -> Date = Date.init) -> LuskoNowPlayingStatus {
        var status = LuskoNowPlayingStatus(app: app)
        guard port.isRunning(app) else {
            status.installed = port.isInstalled(app)
            return status
        }
        status.installed = true
        status.running = true
        status.announcedPlaying = announcement?.playback == .playing
        status.access = port.access(to: app)
        guard status.access == .granted else { return status }
        status.reading = read(app, announcement: announcement, now: now)
        return status
    }

    private func read(_ app: LuskoNowPlayingApp, announcement: LuskoNowPlayingAnnouncement?,
                      now: () -> Date) -> LuskoNowPlayingReading? {
        let state = port.send(.get(.playerState), to: app)
        guard case .code(let code)? = state.value else { return nil }
        let capabilities = port.capabilities(of: app) ?? NotchMusicAutomationCapabilities()
        var reading = LuskoNowPlayingReading(app: app, playback: Self.playback(code), track: nil, position: nil,
                                             sampledAt: now(), shuffle: nil, repeatMode: nil,
                                             controls: Self.controls(capabilities))
        guard reading.playback != .stopped else { return reading }

        var reachable = true
        func ask(_ property: LuskoNowPlayingProperty) -> LuskoNowPlayingValue? {
            guard reachable else { return nil }
            let reply = port.send(.get(property), to: app)
            if reply.endsTheReading { reachable = false }
            return reply.value
        }
        func text(_ property: LuskoNowPlayingProperty) -> String? {
            guard case .text(let text)? = ask(property) else { return nil }
            return Self.clean(text)
        }
        func number(_ property: LuskoNowPlayingProperty) -> Double? {
            guard case .number(let number)? = ask(property), number.isFinite, number >= 0 else { return nil }
            return number
        }

        if let position = capabilities.position {
            reading.position = number(LuskoNowPlayingProperty(.application, position.code))
            reading.sampledAt = now()
        }
        if let title = text(.title) {
            let artist = text(.artist), album = text(.album)
            reading.track = LuskoNowPlayingTrack(
                id: text(.trackID(app)) ?? Self.wordsID(title, artist, album), title: title, artist: artist, album: album,
                duration: number(.duration).flatMap { Self.seconds($0, app: app, position: reading.position) },
                coverAddress: app == .spotify ? text(.coverAddress) : nil)
        } else if announcement?.playback == reading.playback {
            reading.track = announcement?.track
        }
        if let shuffle = capabilities.shuffle,
           case .flag(let on)? = ask(LuskoNowPlayingProperty(.application, shuffle)) { reading.shuffle = on }
        reading.repeatMode = Self.repeatMode(ask(.repeats(app)))

        if reading.track?.duration == nil || reading.position == nil { reading.controls.remove(.seek) }
        if reading.shuffle != nil { reading.controls.insert(.shuffle) }
        if reading.repeatMode != nil { reading.controls.insert(.repeats) }
        return reachable ? reading : nil
    }

    /// True when the player took the command.
    @discardableResult
    func perform(_ command: LuskoNowPlayingCommand, on app: LuskoNowPlayingApp, isPlaying: Bool) -> Bool {
        guard port.isRunning(app), port.access(to: app) == .granted,
              let request = request(for: command, on: app, isPlaying: isPlaying) else { return false }
        if case .answered = port.send(request, to: app) { return true }
        return false
    }

    func request(for command: LuskoNowPlayingCommand, on app: LuskoNowPlayingApp, isPlaying: Bool) -> LuskoNowPlayingRequest? {
        let capabilities = port.capabilities(of: app)
        func event(_ command: NotchPlaybackCommand) -> LuskoNowPlayingRequest? {
            capabilities?.event(for: command, isPlaying: isPlaying).map { .command($0) }
        }
        switch command {
        case .playPause: return event(.toggle)
        case .next: return event(.next)
        case .previous: return event(.previous)
        case .seek(let seconds):
            guard let position = capabilities?.position, seconds.isFinite, (0...604_800).contains(seconds) else { return nil }
            return .set(LuskoNowPlayingProperty(.application, position.code),
                        .number(position.integer ? seconds.rounded() : seconds))
        case .shuffle(let on):
            return capabilities?.shuffle.map { .set(LuskoNowPlayingProperty(.application, $0), .flag(on)) }
        case .repeats(let mode):
            if app == .spotify { return .set(.repeats(app), .flag(mode != .off)) }
            let code = mode == .off ? LuskoNowPlayingCode.repeatOff
                : mode == .all ? LuskoNowPlayingCode.repeatAll : LuskoNowPlayingCode.repeatOne
            return .set(.repeats(app), .code(code))
        }
    }

    /// Apple Music's cover for the song `id`, or nil. Spotify gives an address instead. The song can change while its
    /// cover is on the way, so the player is asked again which song it was.
    func coverData(from app: LuskoNowPlayingApp, for id: String) -> Data? {
        guard app == .music, port.isRunning(app), port.access(to: app) == .granted else { return nil }
        for property in [LuskoNowPlayingProperty.coverRaw, .coverPicture] {
            let reply = port.send(.get(property), to: app)
            if case .data(let data)? = reply.value, !data.isEmpty, data.count <= LuskoNowPlayingCovers.maximumBytes {
                if case .text(let now)? = port.send(.get(.trackID(app)), to: app).value, !id.contains(Self.wordsSeparator),
                   Self.clean(now) != id { return nil }
                return data
            }
            if reply.endsTheReading { return nil }
        }
        return nil
    }

    // MARK: Reading the answers

    static func playback(_ code: UInt32) -> LuskoNowPlayingPlayback {
        switch code {
        case LuskoNowPlayingCode.playing, LuskoNowPlayingCode.forwarding, LuskoNowPlayingCode.rewinding: return .playing
        case LuskoNowPlayingCode.paused: return .paused
        default: return .stopped
        }
    }

    static func repeatMode(_ value: LuskoNowPlayingValue?) -> LuskoNowPlayingRepeat? {
        switch value {
        case .flag(let on): return on ? .all : .off
        case .code(LuskoNowPlayingCode.repeatOff): return .off
        case .code(LuskoNowPlayingCode.repeatOne): return .one
        case .code(LuskoNowPlayingCode.repeatAll): return .all
        default: return nil
        }
    }

    static func controls(_ capabilities: NotchMusicAutomationCapabilities) -> Set<LuskoNowPlayingReading.Control> {
        var controls = Set<LuskoNowPlayingReading.Control>()
        if capabilities.canToggle { controls.insert(.playPause) }
        if capabilities.commands["next track"] != nil { controls.insert(.next) }
        if capabilities.commands["previous track"] != nil { controls.insert(.previous) }
        if capabilities.position != nil { controls.insert(.seek) }
        return controls
    }

    /// The length in seconds. Spotify's dictionary says seconds, but scripts that use it get thousandths. A number that
    /// could be either is settled by the position, which is always seconds: a song cannot be past its own end.
    static func seconds(_ length: Double, app: LuskoNowPlayingApp, position: Double?) -> Double? {
        guard length > 0 else { return nil }
        guard app == .spotify, length >= 10_000 else { return length }
        let thousandths = length / 1000
        if let position, position > thousandths + 2 { return length }
        return thousandths
    }

    static func clean(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return String(text.prefix(500))
    }

    static let wordsSeparator = "\u{1F}"

    /// The id of a song whose player gives none: its words.
    static func wordsID(_ title: String, _ artist: String?, _ album: String?) -> String {
        [title, artist ?? "", album ?? ""].joined(separator: wordsSeparator)
    }
}

// MARK: - Apple events

extension LuskoNowPlayingRequest {
    /// The event for a running process.
    func event(pid: Int32) -> NSAppleEventDescriptor? {
        guard pid > 0 else { return nil }
        let address = NSAppleEventDescriptor(processIdentifier: pid)
        func make(_ eventClass: UInt32, _ eventID: UInt32) -> NSAppleEventDescriptor {
            NSAppleEventDescriptor(eventClass: eventClass, eventID: eventID, targetDescriptor: address,
                                   returnID: AEReturnID(kAutoGenerateReturnID),
                                   transactionID: AETransactionID(kAnyTransactionID))
        }
        switch self {
        case .command(let command):
            return make(command.eventClass, command.eventID)
        case .get(let property):
            guard let specifier = property.specifier else { return nil }
            let event = make(AEEventClass(kAECoreSuite), AEEventID(kAEGetData))
            event.setParam(specifier, forKeyword: keyDirectObject)
            return event
        case .set(let property, let value):
            guard let specifier = property.specifier, let data = value.descriptor else { return nil }
            let event = make(AEEventClass(kAECoreSuite), AEEventID(kAESetData))
            event.setParam(specifier, forKeyword: keyDirectObject)
            event.setParam(data, forKeyword: AEKeyword(keyAEData))
            return event
        }
    }
}

extension LuskoNowPlayingProperty {
    var specifier: NSAppleEventDescriptor? {
        let application = NSAppleEventDescriptor.null()
        let currentTrack = Self.property(LuskoNowPlayingCode.make("pTrk"), of: application)
        switch owner {
        case .application: return Self.property(code, of: application)
        case .track: return currentTrack.flatMap { Self.property(code, of: $0) }
        case .cover:
            return currentTrack.flatMap { Self.first(LuskoNowPlayingCode.make("cArt"), of: $0) }
                .flatMap { Self.property(code, of: $0) }
        }
    }

    private static func property(_ code: UInt32, of container: NSAppleEventDescriptor) -> NSAppleEventDescriptor? {
        object(DescType(typeProperty), form: OSType(formPropertyID), key: NSAppleEventDescriptor(typeCode: code), of: container)
    }

    private static func first(_ element: UInt32, of container: NSAppleEventDescriptor) -> NSAppleEventDescriptor? {
        object(element, form: OSType(formAbsolutePosition), key: NSAppleEventDescriptor(int32: 1), of: container)
    }

    private static func object(_ desired: DescType, form: OSType, key: NSAppleEventDescriptor,
                               of container: NSAppleEventDescriptor) -> NSAppleEventDescriptor? {
        let record = NSAppleEventDescriptor.record()
        record.setDescriptor(NSAppleEventDescriptor(typeCode: desired), forKeyword: AEKeyword(keyAEDesiredClass))
        record.setDescriptor(NSAppleEventDescriptor(enumCode: form), forKeyword: AEKeyword(keyAEKeyForm))
        record.setDescriptor(key, forKeyword: AEKeyword(keyAEKeyData))
        record.setDescriptor(container, forKeyword: AEKeyword(keyAEContainer))
        return record.coerce(toDescriptorType: DescType(typeObjectSpecifier))
    }
}

extension LuskoNowPlayingValue {
    var descriptor: NSAppleEventDescriptor? {
        switch self {
        case .text(let text): return NSAppleEventDescriptor(string: text)
        case .number(let number): return NSAppleEventDescriptor(double: number)
        case .flag(let flag): return NSAppleEventDescriptor(boolean: flag)
        case .code(let code): return NSAppleEventDescriptor(enumCode: code)
        case .data: return nil
        }
    }

    /// Nil for a missing value.
    init?(_ descriptor: NSAppleEventDescriptor) {
        switch descriptor.descriptorType {
        case DescType(typeNull), DescType(typeType): return nil
        case DescType(typeTrue), DescType(typeFalse), DescType(typeBoolean): self = .flag(descriptor.booleanValue)
        case DescType(typeEnumerated): self = .code(descriptor.enumCodeValue)
        case DescType(typeSInt16), DescType(typeSInt32), DescType(typeUInt32), DescType(typeSInt64),
             DescType(typeIEEE32BitFloatingPoint), DescType(typeIEEE64BitFloatingPoint):
            self = .number(descriptor.doubleValue)
        case DescType(typeUnicodeText), DescType(typeUTF8Text), DescType(typeUTF16ExternalRepresentation),
             LuskoNowPlayingCode.make("TEXT"):
            guard let text = descriptor.stringValue else { return nil }
            self = .text(text)
        default: self = .data(descriptor.data)
        }
    }
}

extension LuskoNowPlayingReply {
    init(_ reply: NSAppleEventDescriptor) {
        if let code = reply.paramDescriptor(forKeyword: AEKeyword(keyErrorNumber))?.int32Value, code != 0 {
            self = .failed(Int(code))
        } else {
            self = .answered(reply.paramDescriptor(forKeyword: keyDirectObject).flatMap(LuskoNowPlayingValue.init))
        }
    }
}
