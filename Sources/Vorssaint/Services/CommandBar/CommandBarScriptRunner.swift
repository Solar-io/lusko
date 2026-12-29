// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Runs a saved script link's command in the background, debounced so typing
/// does not spawn a process per keystroke, and cached by exactly what was
/// typed so a later keystroke never overwrites the screen with a stale
/// answer meant for a different query.
///
/// The behavior here is a background process and a timer, not a
/// calculation, so the command bar tests run a copy of it against small
/// scripts they write instead of checking it as a pure function.
final class CommandBarScriptRunner {
    struct Result: Equatable {
        let text: String
    }

    /// How long the query has to sit still before a script actually runs.
    static let debounce: TimeInterval = 0.25

    /// A script still going after this long is stopped. Only the tests pass a
    /// shorter one.
    let timeLimit: TimeInterval

    init(timeLimit: TimeInterval = TimeInterval(CommandBarLinks.scriptTimeLimitSeconds)) {
        self.timeLimit = timeLimit
    }

    /// Called on the main thread whenever a result becomes ready, so the
    /// caller can refresh what is on screen.
    var onResult: (() -> Void)?

    /// Called on the main thread when a script's process starts or stops
    /// counting as going, with the ids of the rows whose script is. Also
    /// for a run that ends with nothing to show, which `onResult` skips; a
    /// caller must not schedule from here, or such a script, having no cached
    /// answer, would be launched over and over.
    var onRunningChange: ((Set<String>) -> Void)?

    // LUSKO: an app opened from Finder has a short PATH; a script still finds what Homebrew and installers put aside.
    var baseEnvironment = ProcessInfo.processInfo.environment

    static func scriptEnvironment(_ base: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        var folders = (base["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin").split(separator: ":").map(String.init)
        for folder in ["/usr/local/bin", "/opt/homebrew/bin"] where !folders.contains(folder) { folders.append(folder) }
        var environment = base
        environment["PATH"] = folders.joined(separator: ":")
        return environment
    }

    private var cache: [String: Result] = [:]
    /// The keys whose process is running right now. Without it, a script
    /// slower than the debounce would be launched again by the next refresh
    /// while the first one is still going, since nothing is cached yet.
    /// Touched only from the main thread, like the cache, so it needs no lock.
    private var inFlight: Set<String> = []
    /// The keys whose run ended with nothing to show. Nothing is cached for
    /// them, so without this set a refresh nobody typed for would launch the
    /// script again. Return still runs it. Cleared with the rest of the
    /// session when the bar closes.
    private var silentKeys: Set<String> = []
    /// What to do with a run's answer once it lands, keyed like the cache.
    /// It holds one at most: the bar copies one answer and closes once, so
    /// only the last Return on a script row decides what happens.
    private var answerHandlers: [String: (Result) -> Void] = [:]
    private var pendingWorkItem: DispatchWorkItem?
    private var generation = 0
    /// LUSKO: one per process still going, kept past `reset()`: closing the bar lets a script finish, a quit does not.
    private var running: [BoundedProcessCancellation] = []

    /// LUSKO: the time limit lives in this process, so a script left behind by a quit would never be stopped.
    func stopRunningScripts() {
        running.forEach { $0.stopProcessGroup() }
        running.removeAll()
        reset()
    }

    /// A result only belongs to the current opening of the bar. Clearing the
    /// session also prevents delayed work from a closed bar from publishing a
    /// stale answer when it opens again.
    func reset() {
        generation &+= 1
        cancelPending()
        cache.removeAll()
        inFlight.removeAll()
        silentKeys.removeAll()
        answerHandlers.removeAll()
        publishRunning()
    }

    /// A query that no longer names a script must not leave its delayed run
    /// behind. Work already executing is bounded by the time limit and its
    /// result is ignored unless this opening still owns it.
    func cancelPending() {
        pendingWorkItem?.cancel()
        pendingWorkItem = nil
    }

    /// The answer for this exact link and argument, if the script already
    /// ran for it.
    func cachedResult(linkID: UUID, argument: String) -> Result? {
        cache[key(linkID, argument)]
    }

    /// Schedules a debounced run, replacing whatever was pending. Does
    /// nothing when a result is already cached for this exact link and
    /// argument, when that same run is still going, or when it already ran
    /// in this opening and printed nothing.
    func schedule(link: CommandBarLink, argument: String) {
        // Whatever waits belongs to words no longer typed, also when this
        // query has nothing to run.
        cancelPending()
        let cacheKey = key(link.id, argument)
        guard cachedResult(linkID: link.id, argument: argument) == nil,
              !inFlight.contains(cacheKey),
              !silentKeys.contains(cacheKey) else { return }
        let workItem = DispatchWorkItem { [weak self] in self?.execute(link: link, argument: argument) }
        pendingWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.debounce, execute: workItem)
    }

    /// Runs at once instead of waiting out the debounce, for the moment
    /// Return is pressed before a result exists yet. `whenAnswered` gets the
    /// result once it lands, also when that same run was already going. It
    /// takes the place of one given for an earlier run, and a Return that
    /// waits for the answer row instead drops that one; it is dropped with
    /// the rest of the session when the bar closes.
    func runNow(link: CommandBarLink, argument: String,
                whenAnswered: ((Result) -> Void)? = nil) {
        guard cachedResult(linkID: link.id, argument: argument) == nil else { return }
        let cacheKey = key(link.id, argument)
        answerHandlers = whenAnswered.map { [cacheKey: $0] } ?? [:]
        guard !inFlight.contains(cacheKey) else { return }
        cancelPending()
        execute(link: link, argument: argument)
    }

    /// A run waits out its debounce or is going.
    var isAwaiting: Bool { pendingWorkItem != nil || !inFlight.isEmpty }

    private func execute(link: CommandBarLink, argument: String) {
        pendingWorkItem = nil
        let cacheKey = key(link.id, argument)
        let runGeneration = generation
        let path = (link.destination as NSString).expandingTildeInPath
        inFlight.insert(cacheKey)
        publishRunning()
        let timeLimit = timeLimit
        let environment = Self.scriptEnvironment(baseEnvironment)  // LUSKO
        let stop = BoundedProcessCancellation()  // LUSKO
        running.append(stop)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let run = BoundedProcessRunner.run(path, [argument], timeout: timeLimit,
                                               maxOutputBytes: 64 * 1024, environment: environment,
                                               cancellation: stop, stopsProcessGroup: true)
            let printed = CommandBarLinks.resultText(String(decoding: run.output, as: UTF8.self))
            // The hop back happens whatever the script printed: a run that
            // ends with nothing to show still has to stop counting as one in
            // flight, or that key would never be runnable again.
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.running.removeAll { $0 === stop }
                guard self.generation == runGeneration else { return }
                self.inFlight.remove(cacheKey)
                self.publishRunning()
                let whenAnswered = self.answerHandlers.removeValue(forKey: cacheKey)
                // What a stopped script had printed is only part of its
                // answer, so it is never shown or copied as one.
                let text = run.timedOut ? self.timedOutText
                    : printed ?? (run.status == 0 ? nil : self.failureText)
                guard let text else {
                    self.silentKeys.insert(cacheKey)
                    return
                }
                let result = Result(text: text)
                self.cache[cacheKey] = result
                self.onResult?()
                whenAnswered?(result)
            }
        }
    }

    private func publishRunning() {
        onRunningChange?(Set(inFlight.map { "link." + $0.prefix { $0 != "|" } }))
    }

    private var failureText: String {
        FeatureStrings.commandBar(L10n.shared.language).scriptRunFailed
    }

    private var timedOutText: String {
        FeatureStrings.commandBar(L10n.shared.language).scriptTimedOut
    }

    private func key(_ linkID: UUID, _ argument: String) -> String {
        "\(linkID.uuidString)|\(argument)"
    }
}
