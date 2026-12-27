// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io

import Foundation

/// Who the root fan helper trusts, and how an already registered one is replaced.
/// The replacement runs the production decisions against doubles.
enum LuskoFanTrustContract {
    enum UserDefaults {
        static let standard = FanControlResumeContract.UserDefaults.Store()
    }
    enum DispatchQueue {
        enum main {
            static func async(execute work: () -> Void) { work() }
            static var expiry: DispatchWorkItem?
            static func asyncAfter(deadline: DispatchTime, execute work: DispatchWorkItem) { expiry = work }
        }
    }
    final class Daemon {
        var events: [String] = []
        var silent = false
        func unregister(completion: (Error?) -> Void) {
            events.append("unregister")
            if !silent { completion(nil) }
        }
        func register() throws { events.append("register") }
        func unregister() throws { events.append("unregister") }
    }
    final class Proxy {
        var reply: FanControlResponse?
        func restoreAutomatic(withReply: @escaping (Data) -> Void) {}
    }
    final class Connection {
        func invalidate() {}
    }
    class Fixture {
        enum AccessState { case enabled, requiresApproval }
        static var appService = Daemon()
        static let replyTimeout: TimeInterval = 30
        static var helperVersion = "bundled"
        static func log(_ message: String) {}
        var accessState = AccessState.enabled
        var error: FanControlErrorCode?
        var isWorking = false
        var registrationAttemptedVersion: String?
        var connection: Connection?
        var replacementHeld = false
        var unansweredRestores = 0
        var helperUnanswered = false
        var reregisterHelper = false
        var requestGeneration = 0
        var requestInFlight = false
        var probeHardware: Int?
        let probeQueue = Foundation.DispatchQueue(label: "lusko.tests.fan-trust")
        var onRefresh: () -> Void = {}
        var restores = 0
        func refresh() { onRefresh() }
        func startTimerIfNeeded() {}
        func restoreAutomatic() { restores += 1 }
        /// What the registered helper answers; nil is one that cannot be spoken to.
        var answer: FanControlResponse?
        var superseded = false
        func beginRequest() -> Int { 1 }
        func finishRequest(_ generation: Int) -> Bool { !superseded }
        func send(handsBack: Bool = false, _ operation: (Proxy, @escaping (Data) -> Void) -> Void,
                  completion: (FanControlResponse?) -> Void) { completion(answer) }
        func apply(_ response: FanControlResponse) { error = response.error }
        func refreshAccessState() {}
        func requestStatus() {}
    }

    static func run(_ suite: TestSuite) {
        // The test build has no signing team, as a build without a Developer ID.
        // A team written into the source, upstream's or anyone's, fails here.
        suite.expect(FanControlIdentifiers.appCodeRequirement == nil
                        && FanControlIdentifiers.helperCodeRequirement == nil,
                     "a build without a signing team trusts no client and no helper")
        let expected = "anchor apple generic"
            + " and certificate 1[field.1.2.840.113635.100.6.2.6] exists"
            + " and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
            + " and certificate leaf[subject.OU] = \"ZRXRQEURGW\""
            + " and identifier \"cloud.noet.lusko\""
        suite.expect(FanControlIdentifiers.codeRequirement(teamID: "ZRXRQEURGW",
                                                           identifier: "cloud.noet.lusko") == expected,
                     "the requirement names one team, one identifier and a Developer ID certificate")
        for (team, identifier) in [("", "cloud.noet.lusko"), ("not set", "cloud.noet.lusko"),
                                   ("ZRXRQEURGW", ""), ("ZRXRQEURGW", "x\" or anchor apple or identifier \"x")] {
            suite.expect(FanControlIdentifiers.codeRequirement(teamID: team, identifier: identifier) == nil,
                         "no requirement is built from \(team) / \(identifier)")
        }

        let key = DefaultsKey.fanControlHelperVersion
        let recovery = DefaultsKey.fanControlRecoveryNeeded
        func replace(installed: String?, recovering: Bool,
                     answer: FanControlResponse?) -> (service: Service, events: [String]) {
            Fixture.appService = Daemon()
            UserDefaults.standard.values = [:]
            UserDefaults.standard.values[key] = installed
            UserDefaults.standard.values[recovery] = recovering
            let service = Service()
            service.answer = answer
            _ = service.replaceRegistrationIfNeeded()
            return (service, Fixture.appService.events)
        }
        let swapped = ["unregister", "register"]
        suite.expect(replace(installed: nil, recovering: false, answer: nil).events == swapped
                        && UserDefaults.standard.string(forKey: key) == "bundled",
                     "a helper with no recorded version is replaced")
        suite.expect(replace(installed: "bundled", recovering: false, answer: nil).events.isEmpty,
                     "the bundled helper is left registered")
        // No answer is no confirmation: the helper and the pending restore stay.
        let silent = replace(installed: "old", recovering: true, answer: nil)
        let service = silent.service
        suite.expect(silent.events.isEmpty && UserDefaults.standard.bool(forKey: recovery)
                        && UserDefaults.standard.string(forKey: key) == "old"
                        && !service.isWorking && service.error == .helperUnavailable,
                     "a helper that does not answer keeps its registration and the pending restore")
        suite.expect(service.replaceRegistrationIfNeeded() && Fixture.appService.events.isEmpty,
                     "while the swap is held, the old helper is not asked anything else")
        var held2 = false
        service.onRefresh = { [unowned service] in held2 = service.replaceRegistrationIfNeeded() }
        service.answer = .success(.empty)
        service.retry()
        suite.expect(held2 && Fixture.appService.events == swapped
                        && !UserDefaults.standard.bool(forKey: recovery),
                     "Try Again retries the restore, and a confirmed one replaces the helper")

        Fixture.appService = Daemon()
        UserDefaults.standard.values = [key: "old", recovery: true]
        let overtaken = Service()
        overtaken.superseded = true
        overtaken.answer = .success(.empty)
        _ = overtaken.replaceRegistrationIfNeeded()
        overtaken.superseded = false
        _ = overtaken.replaceRegistrationIfNeeded()
        suite.expect(Fixture.appService.events == swapped,
                     "a swap overtaken by another request is done on the next look")

        let dead = replace(installed: "old", recovering: true, answer: nil).service
        dead.onRefresh = { [unowned dead] in _ = dead.replaceRegistrationIfNeeded() }
        dead.retry()
        suite.expect(Fixture.appService.events == swapped
                        && UserDefaults.standard.bool(forKey: recovery) && dead.restores == 1,
                     "a helper silent twice is replaced, and the new one is asked to restore")
        var cooling = FanControlSnapshot.empty
        cooling.isCooling = true
        let held = replace(installed: "old", recovering: true,
                           answer: .failure(.controlFailed, snapshot: cooling))
        suite.expect(held.events.isEmpty && UserDefaults.standard.bool(forKey: recovery)
                        && !held.service.isWorking && held.service.error == .helperUnavailable,
                     "a helper still holding the fans is not replaced")
        suite.expect(replace(installed: "old", recovering: true,
                             answer: .success(.empty)).events == swapped,
                     "a helper that handed the fans back is replaced")
        // Allowed and current, yet it cannot be started: only registering it again helps.
        let stuck = replace(installed: "bundled", recovering: false, answer: nil).service
        stuck.onRefresh = { [unowned stuck] in _ = stuck.replaceRegistrationIfNeeded() }
        stuck.retry()
        suite.expect(Fixture.appService.events.isEmpty,
                     "Try Again leaves a current helper that answers registered")
        stuck.helperUnanswered = true
        stuck.retry()
        suite.expect(Fixture.appService.events == swapped && !stuck.reregisterHelper,
                     "Try Again registers a current helper that does not answer again, once")

        let owing = replace(installed: "bundled", recovering: true, answer: nil).service
        owing.onRefresh = { [unowned owing] in _ = owing.replaceRegistrationIfNeeded() }
        owing.helperUnanswered = true
        owing.retry()
        suite.expect(Fixture.appService.events.isEmpty && owing.replacementHeld
                        && UserDefaults.standard.bool(forKey: recovery),
                     "with a restore pending, a silent current helper is asked for it first and kept")
        owing.retry()
        suite.expect(Fixture.appService.events == swapped && owing.restores == 1
                        && UserDefaults.standard.bool(forKey: recovery),
                     "silent twice, it is registered again and the new one is asked to restore")

        var spinning = FanControlSnapshot.empty
        spinning.isCooling = true
        let holding = replace(installed: "bundled", recovering: true, answer: nil).service
        holding.onRefresh = { [unowned holding] in _ = holding.replaceRegistrationIfNeeded() }
        holding.answer = .failure(.controlFailed, snapshot: spinning)
        holding.helperUnanswered = true
        holding.retry()
        suite.expect(Fixture.appService.events.isEmpty && holding.replacementHeld,
                     "a current helper still holding the fans is not registered again")

        Fixture.appService = Daemon()
        Fixture.appService.silent = true
        UserDefaults.standard.values = [:]
        let unanswered = Service()
        _ = unanswered.replaceRegistrationIfNeeded()
        DispatchQueue.main.expiry?.perform()
        suite.expect(!unanswered.isWorking && unanswered.error == .helperUnavailable,
                     "a replacement macOS never answers ends in a failure that can be retried")
    }
}
