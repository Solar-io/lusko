// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko

import Foundation

/// Fan Control is never left stuck: every failure has a button, a helper that
/// never answers counts as failed, and Try Again starts over.
enum LuskoFanRetryContract {
    /// Notes every request. Replies only when given an answer.
    final class Helper: NSObject, FanControlXPCProtocol {
        var asked: [String] = []
        var answer: FanControlResponse?
        private func take(_ request: String, _ reply: (Data) -> Void) {
            asked.append(request)
            if let answer { reply(FanControlIPC.encode(answer)) }
        }
        func status(withReply reply: @escaping (Data) -> Void) { take("status", reply) }
        func startMaximumCooling(withReply reply: @escaping (Data) -> Void) { take("maximum", reply) }
        func applyConfiguration(_ configuration: Data, withReply reply: @escaping (Data) -> Void) { take("apply", reply) }
        func heartbeat(withReply reply: @escaping (Data) -> Void) { take("heartbeat", reply) }
        func restoreAutomatic(withReply reply: @escaping (Data) -> Void) { take("restore", reply) }
    }

    final class Connection {
        var invalidated = false
        func invalidate() { invalidated = true }
    }

    class Fixture {
        static let replyTimeout: TimeInterval = 0.05
        static var helperVersion = "bundled"
        static var appService = LuskoFanTrustContract.Daemon()
        typealias UserDefaults = FanControlResumeContract.UserDefaults
        typealias AppFeature = FanControlResumeContract.AppFeature
        let helper = Helper()
        var accessState = FanControlAccessState.enabled
        var snapshot = FanControlSnapshot.empty
        func refreshAccessState() {}
        func stopIdleWorkIfPossible() {}
        func startObservingSystemState() {}
        func rememberForResume(_ configuration: FanControlConfiguration) {}
        func returnToSystem() {}
        func authorize() {}
        static func log(_ message: String) {}
        var connection: Connection?
        var isWorking = false
        var requestInFlight = false
        var requestGeneration = 0
        var registrationAttemptedVersion: String?
        var replacementHeld = false
        var helperUnanswered = false
        var reregisterHelper = false
        var unansweredRestores = 0
        var probeHardware: Int? = 1
        let probeQueue = DispatchQueue(label: "lusko.tests.fan-retry")
        var error: FanControlErrorCode?
        var events: [String] = []
        func refresh() { events.append("refresh") }
        func startTimerIfNeeded() { events.append("timer") }
        func proxy(errorHandler: @escaping (Connection) -> Void) -> FanControlXPCProtocol? {
            helper
        }
    }

    static func run(_ suite: TestSuite) {
        cardActions(suite)
        silentHelper(suite)
        lateExpiry(suite)
        retry(suite)
        heldSwap(suite)
        versionStamp(suite)
        licenses(suite)
    }

    private static func cardActions(_ suite: TestSuite) {
        func action(_ access: FanControlAccessState = .enabled, _ error: FanControlErrorCode? = nil,
                    fans: Bool = true, cooling: Bool = false, mode: FanControlMode = .system,
                    curveCanRun: Bool = true) -> FanControlCardAction {
            .resolve(accessState: access, error: error, hasFans: fans, isCooling: cooling,
                     mode: mode, curveCanRun: curveCanRun)
        }
        suite.expect(action(.enabled, .helperUnavailable) == .retry
                && action(.enabled, .helperUnavailable, fans: false) == .retry
                && action(.notRegistered, .helperUnavailable, fans: false) == .retry,
               "a helper that failed offers Try Again")
        suite.expect(action(.enabled, .controlFailed) == .retry
                && action(.enabled, .controlFailed, fans: false, mode: .manual) == .retry
                && action(.enabled, .controlFailed, mode: .curve, curveCanRun: false) == .retry,
               "a failed control with nothing to apply offers Try Again")
        suite.expect(action(.enabled, .alreadyControlled) == .retry
                && action(.notRegistered, .unsupportedHardware, fans: false) == .retry
                && action(.requiresApproval, .authorizationRequired, fans: false) == .retry,
               "every other failure that can pass offers Try Again")
        suite.expect(action(.enabled, .noFans, fans: false) == .none
                && action(.unavailable, .helperUnavailable) == .none,
               "a Mac without fans, or a build without control, has nothing to retry")
        suite.expect(action(.notRegistered) == .allow
                && action(.requiresApproval) == .openSettings
                && action() == .none
                && action(cooling: true) == .returnToSystem
                && action(mode: .manual) == .applyManual
                && action(.enabled, .controlFailed, mode: .manual) == .applyManual
                && action(mode: .curve, curveCanRun: false) == .applyCurve
                && action(.enabled, .helperUnavailable, cooling: true) == .returnToSystem,
               "the card keeps its usual buttons")
    }

    private static func silentHelper(_ suite: TestSuite) {
        let service = Service()
        let connection = Connection()
        service.connection = connection
        var replies: [FanControlResponse?] = []
        service.send({ proxy, reply in proxy.status(withReply: reply) },
                     completion: { replies.append($0) })
        let deadline = Date().addingTimeInterval(2)
        while replies.isEmpty, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        suite.expect(replies.count == 1 && replies.first == .some(nil),
                     "a request the helper never answers fails once")
        suite.expect(connection.invalidated && service.connection == nil,
                     "the silent connection is dropped, so the helper hands the fans back")
        suite.expect(service.helperUnanswered, "a helper that did not answer in time is remembered")
        service.reregisterHelper = true
        service.unansweredRestores = 1
        service.helper.answer = .success(.empty)
        service.requestStatus()
        settle { !service.requestInFlight }
        suite.expect(!service.helperUnanswered && !service.reregisterHelper,
                     "one that answers again is not registered again")
        suite.expect(service.unansweredRestores == 0, "an answer starts the unanswered-restore count over")
    }

    private static func lateExpiry(_ suite: TestSuite) {
        let service = Service()
        let used = Connection()
        let newer = Connection()
        service.connection = used
        var replied = false
        service.send({ proxy, reply in proxy.status(withReply: reply) },
                     completion: { _ in replied = true })
        service.connection = newer
        let deadline = Date().addingTimeInterval(2)
        while !replied, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        suite.expect(replied && used.invalidated && !newer.invalidated && service.connection === newer,
                     "an expiring request leaves a newer connection alone")
    }

    private static func retry(_ suite: TestSuite) {
        let service = Service()
        let connection = Connection()
        service.connection = connection
        service.error = .helperUnavailable
        service.requestInFlight = true
        service.registrationAttemptedVersion = "9"
        service.retry()
        service.probeQueue.sync {}
        suite.expect(connection.invalidated && service.connection == nil && !service.requestInFlight
                && service.requestGeneration == 1 && service.registrationAttemptedVersion == nil
                && service.probeHardware == nil && service.error == nil
                && service.events == ["refresh", "timer"],
               "Try Again drops what the failed attempt left and asks again")
        service.events = []
        service.isWorking = true
        service.retry()
        suite.expect(service.events.isEmpty, "Try Again waits for a request already running")
    }

    private static func settle(_ done: () -> Bool) {
        let deadline = Date().addingTimeInterval(2)
        while !done(), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
    }

    private static func heldSwap(_ suite: TestSuite) {
        let service = Service()
        var cooling = FanControlSnapshot.empty
        cooling.isCooling = true
        service.snapshot = cooling
        service.replacementHeld = true
        service.helper.answer = .success(.empty)
        service.heartbeat()
        settle { !service.requestInFlight }
        service.requestStatus()
        settle { !service.requestInFlight }
        suite.expect(service.helper.asked.isEmpty && service.error == .helperUnavailable,
                     "a held helper gets no heartbeat and no status request")
        service.applyConfiguration(.manual(level: 60))
        settle { !service.helper.asked.isEmpty && !service.isWorking }
        suite.expect(service.helper.asked == ["restore"],
                     "a speed asked of a held helper is not sent, only the hand-back")
        suite.expect(!service.snapshot.isCooling && service.error == .helperUnavailable,
                     "the hand-back works, and Try Again stays on the card")
    }

    private static func versionStamp(_ suite: TestSuite) {
        let key = DefaultsKey.fanControlHelperVersion
        FanControlResumeContract.UserDefaults.standard.values = [key: "old"]
        let service = Service()
        service.helper.answer = .success(.empty)
        service.requestStatus()
        settle { !service.requestInFlight }
        suite.expect(service.helper.asked == ["status"]
                && FanControlResumeContract.UserDefaults.standard.string(forKey: key) == "old",
               "a status reply does not record the helper as the current one")
    }

    private static func licenses(_ suite: TestSuite) {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("lusko-licenses-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in ["zlib.txt", "NOTICE", "Apache-2.0.txt", "LICENSE"] {
            try? Data("text of \(name)".utf8).write(to: folder.appendingPathComponent(name))
        }
        let helper = folder.appendingPathComponent("writer", isDirectory: true)
        try? FileManager.default.createDirectory(at: helper, withIntermediateDirectories: true)
        try? Data("typos".utf8).write(to: helper.appendingPathComponent("typo-NOTICE.txt"))
        let files = LuskoLicenseTexts.files(in: folder)
        suite.expect(files.map(\.lastPathComponent) == ["LICENSE", "NOTICE", "Apache-2.0.txt", "typo-NOTICE.txt", "zlib.txt"],
                     "About lists the app's licence first, then the third-party texts")
        suite.expect(files.first.map(LuskoLicenseTexts.text) == "text of LICENSE",
                     "About shows the text of a licence")
    }
}
