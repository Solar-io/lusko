// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// First Run (docs/lusko/WPN-FILER-REBUILD.md Slice 10, rewritten in §0.13; docs/lusko/filer-design/First-Run.dc.html for the look). PURE and TEST-LINKED: Foundation and Combine.
//
// Three questions and then Workbench with the person's prompt loaded: who reads the files, which folder to try, and an empty place for the result. Nothing here reads a file's
// content, starts watching a folder or moves anything: the choices are handed to Workbench, and Workbench is the page that runs. Starter rules were cut (§0.13), so First Run
// writes no rule. Every way out lands on Workbench, so a person with no provider, or a provider that failed, is never stuck on a step.

import Combine
import Foundation

enum FilerFirstRunStep: Int, CaseIterable, Equatable, Sendable {
    case provider, folder, output

    var number: Int { rawValue + 1 }
    static var count: Int { allCases.count }

    var counter: String { String(format: LuskoToolWords.text("Step %d of %d"), number, Self.count) }

    var title: String {
        switch self {
        case .provider: return LuskoToolWords.text("Choose who reads your files")
        case .folder: return LuskoToolWords.text("Choose a folder to try")
        case .output: return LuskoToolWords.text("Choose an empty place for the result")
        }
    }

    var detail: String {
        switch self {
        case .provider: return LuskoToolWords.text("Filer reads each file on this Mac, then sends what it read to this provider. Nothing is sent until you press Run.")
        case .folder: return LuskoToolWords.text("Filer plans how to organize this folder when you press Run. It does not start watching it, and nothing in it moves.")
        case .output: return LuskoToolWords.text("Filer designs its folders here. Only the names of folders already inside are read, and nothing is written until you approve it.")
        }
    }

    var identifier: String { "filer.firstrun.step.\(rawValue + 1)" }
}

/// What counting a folder found, in plain words.
struct FilerFirstRunCount: Equatable, Sendable {
    var count = 0
    var capped = false
    /// Why this folder cannot be used, in words that name it. Choosing another is the way on.
    var problem: String?

    var words: String { problem ?? (count == 0 ? FilerFirstRun.noFilesWords : FilerStrings.countOfFiles(count, capped: capped)) }
}

/// What is already in the place chosen for the result.
struct FilerFirstRunOutputLook: Equatable, Sendable {
    var folders = 0
    var files = 0
    var problem: String?

    var isEmpty: Bool { folders == 0 && files == 0 }

    var words: String {
        if let problem { return problem }
        if isEmpty { return LuskoToolWords.text("Empty.") }
        return String(format: LuskoToolWords.text("Not empty: %@ and %@. The model is told the folder names, and what Filer files goes in beside them."),
                      LuskoToolWords.counted(folders, one: "folder", many: "folders"), LuskoToolWords.counted(files, one: "file", many: "files"))
    }
}

enum FilerFirstRun {
    /// `meta` key in the library: nil before First Run has ever opened.
    static let metaKey = "firstRun"
    static let open = "open"
    static let done = "done"

    /// The folders a person most often wants to try. They are offered and not looked at: counting one is what asks macOS for permission, so it waits until it is chosen.
    static func suggestedFolders(home: String = NSHomeDirectory()) -> [(name: String, path: String)] {
        [LuskoToolWords.text("Downloads"), LuskoToolWords.text("Desktop"), LuskoToolWords.text("Documents")].filter { FilerDiscovery.isDirectory((home as NSString).appendingPathComponent($0)) }.map { ($0, "~/" + $0) }
    }

    /// Whether the window opens on First Run. It carries on where a person left it. Otherwise it opens only on a Filer with nothing set up yet: no provider, no folder, no rule, no proposal, no run.
    static func isDue(marker: String?, config: FilerConfig, proposals: Int, runs: Int) -> Bool {
        if marker == done { return false }
        if marker == open { return true }
        return config.ai.providers.isEmpty && config.folders.isEmpty && config.rules.isEmpty && proposals == 0 && runs == 0
    }

    /// The configuration after Start Over: no rule, no folder, what happens when nothing fits back to where it began. Providers, prompts and templates are the person's work and stay.
    static func startingOver(_ config: FilerConfig) -> FilerConfig {
        var next = config
        next.instructions = nil
        next.rules = []
        next.folders = []
        next.whenNothingFits = FilerWhenNothingFits()
        return next
    }

    /// What Start Over would take away, or nil when there is nothing to lose and no reason to ask.
    static func startOverLoss(config: FilerConfig, proposals: Int) -> String? {
        let rules = config.rules.count + ((config.instructions?.isEmpty ?? true) ? 0 : 1)
        var parts: [String] = []
        if rules > 0 { parts.append(LuskoToolWords.counted(rules, one: "rule", many: "rules")) }
        if !config.folders.isEmpty { parts.append(LuskoToolWords.counted(config.folders.count, one: "watched folder", many: "watched folders")) }
        if proposals > 0 { parts.append(LuskoToolWords.counted(proposals, one: "open proposal", many: "open proposals")) }
        guard !parts.isEmpty else { return nil }
        return String(format: LuskoToolWords.text("This removes %@. Your files stay where they are, and your prompts, templates, providers and History are kept."),
                      LuskoLocale.list(parts))
    }

    /// Where the provider step stands, in words that point at the control beside them. `ready` is the service's own answer, through the gate. `ai` is
    /// what the gate reads (`FilerConfig.gateAI`): the models are chosen in Lusko settings, AI Models, so the way on is that button.
    static func providerLine(ai: LuskoAIConfig, ready: Bool, name: String, problem: String?) -> String {
        if ready { return String(format: LuskoToolWords.text("%@ is set up. Nothing is sent until you press Run."), name) }
        if !ai.enabled { return LuskoToolWords.text("Turn on Use AI, then add a model in Lusko settings.") }
        if ai.textProvider == nil { return LuskoToolWords.text("Add or choose a model in Lusko settings.") }
        return problem ?? LuskoToolWords.text("This model is not ready yet.")
    }

    static var noFilesWords: String {
        LuskoToolWords.text("No files here, or macOS has not let Lusko look. Choose another folder, or allow it in System Settings, Privacy & Security, Files & Folders.")
    }
    static var wayOut: String { LuskoToolWords.text("Nothing moves until you approve it.") }

    /// The local path, beside Continue on the provider step (Astra j3y9e): Filer watches folders and reads files on this Mac with no
    /// provider, so a person without one is never held at step 1. It lands where that path starts.
    static var continueWithoutAI: String { LuskoToolWords.text("Continue without AI") }
    static var continueWithoutAIHelp: String {
        LuskoToolWords.text("Watch folders and read files on this Mac without a model. You can add one later in Lusko settings, AI Models.")
    }
    static let withoutAILanding = FilerPage.watched
}

/// One run through First Run. The screen draws this; the service gives it the two things that take time and hands its answers to Workbench.
final class FilerFirstRunModel: ObservableObject {
    @Published private(set) var step = FilerFirstRunStep.provider
    /// `~/…` as a person reads it.
    @Published private(set) var folder = ""
    @Published private(set) var output = ""
    @Published private(set) var folderCount: FilerFirstRunCount?
    @Published private(set) var outputLook: FilerFirstRunOutputLook?

    private let count: (String, @escaping (FilerFirstRunCount) -> Void) -> Void
    private let look: (String, @escaping (FilerFirstRunOutputLook) -> Void) -> Void
    private var asked = ""

    /// `count` and `look` answer once, on the main thread, however long the folder takes.
    init(folder: String = "", output: String = "", count: @escaping (String, @escaping (FilerFirstRunCount) -> Void) -> Void, look: @escaping (String, @escaping (FilerFirstRunOutputLook) -> Void) -> Void) {
        self.count = count
        self.look = look
        if !folder.isEmpty { choose(folder: folder) }
        if !output.isEmpty { choose(output: output) }
    }

    var counting: Bool { !folder.isEmpty && folderCount == nil }
    var looking: Bool { !output.isEmpty && outputLook == nil }
    var hasChoices: Bool { !folder.isEmpty || !output.isEmpty }

    /// Whether "Continue without AI" stands beside Continue: on the provider step, while Continue is held back for want of a provider.
    func offersContinueWithoutAI(providerReady: Bool) -> Bool {
        step == .provider && !canContinue(providerReady: providerReady)
    }

    func canContinue(providerReady: Bool) -> Bool {
        switch step {
        case .provider: return providerReady
        case .folder: return !folder.isEmpty && folderCount != nil && folderCount?.problem == nil
        case .output: return !output.isEmpty && outputLook != nil && outputLook?.problem == nil
        }
    }

    func choose(folder path: String) {
        guard path != folder else { return }
        folder = path
        folderCount = nil
        asked = path
        count(path) { [weak self] result in
            guard let self, self.asked == path else { return }
            self.folderCount = result
        }
    }

    func choose(output path: String) {
        guard path != output else { return }
        output = path
        outputLook = nil
        look(path) { [weak self] result in
            guard let self, self.output == path else { return }
            self.outputLook = result
        }
    }

    func next() {
        guard let following = FilerFirstRunStep(rawValue: step.rawValue + 1) else { return }
        step = following
    }

    func back() {
        guard let before = FilerFirstRunStep(rawValue: step.rawValue - 1) else { return }
        step = before
    }
}
