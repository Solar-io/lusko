// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// The Filer window (docs/lusko/WPN-FILER-REBUILD.md §8). PURE and TEST-LINKED: Foundation and Combine only. The places the sidebar
// goes, their copy, and the stable accessibility identifiers the proof kit (Tools/lusko-filer-proof.sh) addresses them by. The views in
// `Surface/` only draw what this file says.

import Combine
import Foundation

/// A sidebar destination. The raw value is the identifier suffix, so `filer.nav.<raw>` is the button and `filer.page.<raw>` its page.
enum FilerPage: String, CaseIterable, Identifiable, Equatable {
    case inbox, library, history, prompt, rules, templates, workbench, preview, watched

    var id: String { rawValue }

    /// The order the proof kit walks them, and the sidebar draws them in.
    static let sidebarOrder: [FilerPage] = [.inbox, .library, .history, .prompt, .rules, .templates, .workbench, .preview, .watched]

    /// Decision 41: what you use, and what you set up. Watched sits apart at the foot of the sidebar.
    static var sidebarGroups: [(title: String, pages: [FilerPage])] { [(LuskoToolWords.text("Work"), [.inbox, .library, .history]), (LuskoToolWords.text("Set up"), [.prompt, .rules, .templates, .workbench, .preview])] }

    var title: String {
        switch self {
        case .inbox: return LuskoToolWords.text("Inbox")
        case .rules: return LuskoToolWords.text("Rules")
        case .library: return LuskoToolWords.text("Library")
        case .history: return LuskoToolWords.text("History")
        case .prompt: return LuskoToolWords.text("Prompt")
        case .templates: return LuskoToolWords.text("Templates")
        case .workbench: return LuskoToolWords.text("Workbench")
        case .preview: return LuskoToolWords.text("Preview")
        case .watched: return LuskoToolWords.text("Watched folders")
        }
    }

    /// The line beside the title, verbatim from the design boards.
    var subtitle: String? {
        switch self {
        case .inbox, .library, .history, .prompt, .templates, .workbench, .preview: return nil
        case .rules: return LuskoToolWords.text("Filer reads all of these together and uses judgement.")
        case .watched: return LuskoToolWords.text("New files wait in Inbox unless a folder has Auto on. Everything here is searchable in Library.")
        }
    }

    /// SF Symbol for the sidebar row.
    var symbol: String {
        switch self {
        case .inbox: return "tray"
        case .rules: return "list.bullet.rectangle"
        case .library: return "books.vertical"
        case .history: return "clock.arrow.circlepath"
        case .prompt: return "text.quote"
        case .templates: return "square.stack"
        case .workbench: return "hammer"
        case .preview: return "doc.text.magnifyingglass"
        case .watched: return "eye"
        }
    }

    /// Command and this number goes to the page: the sidebar's own order, from 1.
    var shortcutNumber: Int { (Self.sidebarOrder.firstIndex(of: self) ?? 0) + 1 }

    /// The button in the Rules header (the board's word, on the page's own title line).
    static var rulesPreviewTitle: String { LuskoToolWords.text("Preview") }

    // MARK: honest empty states

    var emptyTitle: String {
        switch self {
        case .inbox: return LuskoToolWords.text("Inbox is clear")
        case .rules: return LuskoToolWords.text("No rules yet")
        case .library: return LuskoToolWords.text("Library is empty")
        case .history: return LuskoToolWords.text("No history yet")
        case .prompt: return LuskoToolWords.text("No prompt yet")
        case .templates: return LuskoToolWords.text("No templates yet")
        case .workbench: return LuskoToolWords.text("Nothing to test yet")
        case .preview: return LuskoToolWords.text("Nothing to preview yet")
        case .watched: return LuskoToolWords.text("No watched folders")
        }
    }

    /// Inbox with files still waiting has nothing to approve yet, which is not the same as being clear.
    func emptyTitle(waiting: Int, language: AppLanguage = LuskoLocale.language) -> String {
        guard self == .inbox, waiting > 0 else { return emptyTitle }
        return LuskoToolWords.text("Nothing to approve yet", language: language)
    }

    var emptyDetail: String {
        switch self {
        case .inbox: return LuskoToolWords.text("New files land here once Filer has read them.")
        case .rules: return LuskoToolWords.text("Rules are sentences that say where files go. You will write them here.")
        case .library: return LuskoToolWords.text("Files Filer has read appear here, and you can search them by what is in them.")
        case .history: return LuskoToolWords.text("Every move Filer makes is listed here, and every move can be undone.")
        case .prompt: return LuskoToolWords.text("Your prompt opens here once the library is ready.")
        case .templates: return LuskoToolWords.text("Templates open once the library is ready.")
        case .workbench: return LuskoToolWords.text("Workbench opens once the library is ready.")
        case .preview: return LuskoToolWords.text("Preview opens once the library is ready.")
        case .watched: return LuskoToolWords.text("Folders you ask Filer to watch are listed here.")
        }
    }

    // MARK: accessibility identifiers

    var navID: String { "filer.nav.\(rawValue)" }
    var pageID: String { "filer.page.\(rawValue)" }
    var emptyID: String { "filer.empty.\(rawValue)" }
    var emptyTitleID: String { "filer.empty.\(rawValue).title" }
}

/// Which page the window shows. A surface that opens the window sets a page; the root view reads it. One instance, so the window, the
/// sidebar and a deep link agree.
@MainActor
final class FilerNavigation: ObservableObject {
    static let shared = FilerNavigation()
    static let syncAnchor = "filer.settings.anchor.sync"
    @Published var page: FilerPage = .inbox
    /// Library's search field takes the keyboard when it next can (the panel's Search Files).
    @Published var wantsSearch = false
    /// The Add Folder flow starts when the page can take it: the sidebar's and the empty Watched page's Add Folder set this.
    @Published var wantsAddFolder = false

    /// Add Folder from anywhere in the window: Watched folders comes up and its flow begins.
    func requestAddFolder() {
        page = .watched
        wantsAddFolder = true
    }

    /// The part of Filer's settings to scroll to, used once. The settings are Filer's page in Lusko's window, not a page of this one
    /// (`FilerFeature.openSettings(at:)` sets this and brings that page up).
    @Published var settingsAnchor: String?
}

/// Identifiers for everything that is not a page.
enum FilerIdentifiers {
    static let window = "filer.window"
    static let sidebar = "filer.sidebar"
    static let title = "filer.title"
    static let subtitle = "filer.subtitle"
    static let status = "filer.status"
    static let dropWell = "filer.drop"
    static let settings = "filer.settings"
    static let devChosen = "filer.dev.chosen"
    static let watchedAdd = "filer.watched.add"
    static let watchedPauseAll = "filer.watched.pauseAll"
    static let watchedList = "filer.watched.list"
    static let watchedActivity = "filer.watched.activity"
    static let addSheet = "filer.add.sheet"
    static let addCount = "filer.add.count"
    static let addSent = "filer.add.sent"
    static let addProvider = "filer.add.provider"
    static let addError = "filer.add.error"
    static let addPropose = "filer.add.propose"
    static let addReads = "filer.add.reads"
    static let addSetup = "filer.add.setup"
    static let settingsPage = "filer.settings.page"
    static let settingsFilesPerHour = "filer.settings.filesPerHour"
    static let settingsBattery = "filer.settings.battery"
    static let settingsFolderTimeout = "filer.settings.folderTimeout"
    static let settingsWhy = "filer.settings.why"
    static let settingsSetUpAgain = "filer.settings.setUpAgain"
    static let settingsStartOver = "filer.settings.startOver"
    static let firstRun = "filer.firstrun"
    static let firstRunContinue = "filer.firstrun.continue"
    static let firstRunWithoutAI = "filer.firstrun.withoutAI"
    static let sidebarAddFolder = "filer.sidebar.addFolder"
    static let emptyAddFolder = "filer.empty.watched.addFolder"
    static let firstRunBack = "filer.firstrun.back"
    static let firstRunSkip = "filer.firstrun.skip"
    static let firstRunStartOver = "filer.firstrun.startOver"
    static let firstRunProvider = "filer.firstrun.provider"
    static let firstRunChoose = "filer.firstrun.choose"
    static let firstRunCount = "filer.firstrun.count"
    static let firstRunOutput = "filer.firstrun.output"
    static let firstRunOutputLook = "filer.firstrun.outputLook"
    static func firstRunFolder(_ name: String) -> String { "filer.firstrun.folder.\(name)" }
    static let libraryRelated = "filer.library.related"
    static let addConfirm = "filer.add.confirm"
    static let addCancel = "filer.add.cancel"
    static let librarySearch = "filer.library.search"
    static let libraryCount = "filer.library.count"
    static let libraryList = "filer.library.list"
    static let libraryNone = "filer.library.noresults"
    static let libraryInspector = "filer.library.inspector"
    static let libraryInspectorToggle = "filer.library.inspectorToggle"
    static let libraryContents = "filer.library.contents"
    static let libraryCorrect = "filer.library.correct"
    static let libraryCorrectText = "filer.library.correctText"
    static let libraryWhy = "filer.library.why"
    static let libraryWhere = "filer.library.where"
    static let libraryShow = "filer.library.show"
    static let libraryOpen = "filer.library.open"
    static let inboxList = "filer.inbox.list"
    static let inboxSelectAll = "filer.inbox.selectAll"
    static let inboxSelection = "filer.inbox.selection"
    static let inboxClear = "filer.inbox.clear"
    static let inboxApproveSure = "filer.inbox.approveSure"
    static let inboxApproveChecked = "filer.inbox.approveChecked"
    static let inboxSkipChecked = "filer.inbox.skipChecked"
    static let inboxInspectorToggle = "filer.inbox.inspectorToggle"
    static let disabledNote = "filer.inbox.disabledNote"
    static let inspector = "filer.inspector"
    static let inspectorName = "filer.inspector.name"
    static let inspectorWas = "filer.inspector.was"
    static let inspectorDescription = "filer.inspector.description"
    static let inspectorDestination = "filer.inspector.destination"
    static let inspectorChange = "filer.inspector.change"
    static let inspectorChoose = "filer.inspector.choose"
    static let inspectorWhy = "filer.inspector.why"
    static let inspectorProblem = "filer.inspector.problem"
    static let inspectorNotice = "filer.inspector.notice"
    static let inspectorEdited = "filer.inspector.edited"
    static let inspectorSkip = "filer.inspector.skip"
    static let inspectorCorrect = "filer.inspector.correct"
    static let inspectorCorrectText = "filer.inspector.correctText"
    static let inspectorCorrectSave = "filer.inspector.correctSave"
    static let inspectorCorrectCancel = "filer.inspector.correctCancel"
    static let inspectorMakeRule = "filer.inspector.makeRule"
    static let inboxRecheck = "filer.inbox.recheck"
    static let inspectorApprove = "filer.inspector.approve"
    static let rulesInstructions = "filer.rules.instructions"
    static let rulesAddFiling = "filer.rules.addFiling"
    static let rulesAddNaming = "filer.rules.addNaming"
    static let rulesAddButton = "filer.rules.addButton"
    static let rulesPreview = "filer.rules.preview"
    static let rulesNotice = "filer.rules.notice"
    static let rulesArchive = "filer.rules.archive"
    static let rulesPlaceAdd = "filer.rules.places.add"
    static func rulesPlace(_ folder: String) -> String { "filer.rules.places.\(folder)" }
    static func rulesPlaceRemove(_ folder: String) -> String { "filer.rules.places.\(folder).remove" }
    static let rulesSuggestions = "filer.rules.suggestions"
    static let rulesPreviewFiles = "filer.rules.previewFiles"
    static let rulesAdd = "filer.rules.add"
    static let rulesTrash = "filer.rules.trash"
    static let ruleSheet = "filer.rule.sheet"
    static let ruleSheetText = "filer.rule.sheet.text"
    static let ruleSheetSave = "filer.rule.sheet.save"
    static let ruleSheetCancel = "filer.rule.sheet.cancel"
    static let ruleSheetTry = "filer.rule.sheet.try"
    static let ruleSheetRemove = "filer.rule.sheet.remove"
    static func ruleSheetAction(_ kind: String) -> String { "filer.rule.sheet.action.\(kind)" }
    static func ruleSheetField(_ kind: String, _ key: String) -> String { "filer.rule.sheet.\(kind).\(key)" }
    static let promptEditor = "filer.prompt.editor"
    static let promptTabs = "filer.prompt.tabs"
    static let promptCount = "filer.prompt.count"
    static let promptNote = "filer.prompt.note"
    static let promptSave = "filer.prompt.save"
    static let promptRevert = "filer.prompt.revert"
    static let promptFrame = "filer.prompt.frame"
    static let promptTry = "filer.prompt.try"
    static let promptDiff = "filer.prompt.diff"
    static let promptRestore = "filer.prompt.restore"
    static let promptNotice = "filer.prompt.notice"
    static func promptVersion(_ n: Int) -> String { "filer.prompt.version.\(n)" }
    static func promptToken(_ token: String) -> String { "filer.prompt.token.\(token)" }
    static let treeCount = "filer.tree.count"
    static let previewFolder = "filer.preview.folder"
    static let previewRun = "filer.preview.run"
    static let previewStop = "filer.preview.stop"
    static let previewRuns = "filer.preview.runs"
    static let previewPane = "filer.preview.pane"
    static let previewStale = "filer.preview.stale"
    static let previewStaleRun = "filer.preview.stale.run"
    static let previewNotice = "filer.preview.notice"
    static let previewHeadline = "filer.preview.headline"
    static let previewCoverage = "filer.preview.coverage"
    static let previewProgress = "filer.preview.progress"
    static let previewList = "filer.preview.list"
    static let previewTickAll = "filer.preview.tickAll"
    static let previewFilterFolder = "filer.preview.filter.folder"
    static let previewApply = "filer.preview.apply"
    static let previewApplyNote = "filer.preview.applyNote"
    static let previewAll = "filer.preview.all"
    static let previewEstimate = "filer.preview.estimate"
    static let previewConfirm = "filer.preview.confirm"
    static let previewConfirmRun = "filer.preview.confirm.run"
    static let previewConfirmCancel = "filer.preview.confirm.cancel"
    static func previewScope(_ word: String) -> String { "filer.preview.scope.\(word)" }
    static func previewFilter(_ id: String) -> String { "filer.preview.filter.\(id)" }
    static func previewSide(_ word: String) -> String { "filer.preview.side.\(word)" }
    static func previewRow(_ id: Int64) -> String { "filer.preview.row.\(id)" }
    static func previewRowBox(_ id: Int64) -> String { "filer.preview.row.\(id).box" }
    static func previewEditName(_ id: Int64) -> String { "filer.preview.row.\(id).name" }
    static func previewEditFolder(_ id: Int64) -> String { "filer.preview.row.\(id).folder" }
    static func previewEditPlace(_ id: Int64) -> String { "filer.preview.row.\(id).place" }
    static func previewEditSave(_ id: Int64) -> String { "filer.preview.row.\(id).save" }
    static func previewEditProblem(_ id: Int64) -> String { "filer.preview.row.\(id).problem" }
    static func folderRun(_ id: String) -> String { "filer.folder.\(id).run" }
    static let templatesList = "filer.templates.list"
    static let templatesForm = "filer.templates.form"
    static let templatesNotice = "filer.templates.notice"
    static let templatesDuplicate = "filer.templates.duplicate"
    static let templatesDelete = "filer.templates.delete"
    static let templatesWorkbench = "filer.templates.workbench"
    static let templatesName = "filer.templates.name"
    static let templatesPrompt = "filer.templates.prompt"
    static let templatesVersion = "filer.templates.version"
    static let templatesAllRules = "filer.templates.allRules"
    static let templatesNoPlace = "filer.templates.noPlace"
    static let templatesPlaceAdd = "filer.templates.place.add"
    static let templatesMapping = "filer.templates.mapping"
    static let templatesProvider = "filer.templates.provider"
    static let templatesLocation = "filer.templates.location"
    static let templatesWeb = "filer.templates.web"
    static let templatesKeepCalls = "filer.templates.keepCalls"
    static let templatesAutoNotes = "filer.templates.autoNotes"
    static let templatesSpeech = "filer.templates.speech"
    static let templatesScenes = "filer.templates.scenes"
    static let templatesSpeechLanguage = "filer.templates.speechLanguage"
    static let templatesTidy = "filer.templates.tidy"
    static func templateRow(_ id: String) -> String { "filer.template.\(id)" }
    static func templatesRule(_ id: String) -> String { "filer.templates.rule.\(id)" }
    static func templatesAction(_ kind: String) -> String { "filer.templates.action.\(kind)" }
    static func templatesPlaceRemove(_ id: String) -> String { "filer.templates.place.\(id).remove" }
    static func templatesApply(_ word: String) -> String { "filer.templates.apply.\(word)" }
    static func templatesModel(_ job: String) -> String { "filer.templates.model.\(job)" }
    static func templatesDepth(_ word: String) -> String { "filer.templates.depth.\(word)" }
    static func templatesScope(_ word: String) -> String { "filer.templates.scope.\(word)" }
    static func folderTemplate(_ id: String) -> String { "filer.folder.\(id).template" }
    static let benchRun = "filer.bench.run"
    static let benchStop = "filer.bench.stop"
    static let benchRuns = "filer.bench.runs"
    static let benchSave = "filer.bench.save"
    static let benchOpenPreview = "filer.bench.openPreview"
    static let benchSetup = "filer.bench.setup"
    static let benchSource = "filer.bench.source"
    static let benchChooseFiles = "filer.bench.chooseFiles"
    static let benchOutput = "filer.bench.output"
    static let benchTemplate = "filer.bench.template"
    static let benchPromptVersion = "filer.bench.promptVersion"
    static let benchEditPrompt = "filer.bench.editPrompt"
    static let benchProvider = "filer.bench.provider"
    static let benchDepth = "filer.bench.depth"
    static let benchEstimate = "filer.bench.estimate"
    static let benchHeadline = "filer.bench.headline"
    static let benchChanges = "filer.bench.changes"
    static let benchNotice = "filer.bench.notice"
    static let benchProgress = "filer.bench.progress"
    static let benchList = "filer.bench.list"
    static let benchDetail = "filer.bench.detail"
    static let benchConfirm = "filer.bench.confirm"
    static let benchConfirmRun = "filer.bench.confirm.run"
    static let benchConfirmCancel = "filer.bench.confirm.cancel"
    static let benchClearRuns = "filer.bench.clearRuns"
    static func benchRow(_ id: Int64) -> String { "filer.bench.row.\(id)" }
    static func benchView(_ raw: String) -> String { "filer.bench.view.\(raw)" }
    static func benchTab(_ raw: String) -> String { "filer.bench.tab.\(raw)" }
    static func benchNumber(_ id: String) -> String { "filer.bench.number.\(id)" }
    static func benchModel(_ job: String) -> String { "filer.bench.model.\(job)" }
    static func inboxMode(_ mode: FilerInboxMode) -> String { "filer.inbox.mode.\(mode.rawValue)" }
    static func inboxSection(_ id: String) -> String { "filer.inbox.section.\(id)" }
    static func inboxSectionBox(_ id: String) -> String { "filer.inbox.section.\(id).box" }
    static func inboxSectionApprove(_ id: String) -> String { "filer.inbox.section.\(id).approve" }
    static func inboxRowTrash(_ id: Int64) -> String { "filer.inbox.row.\(id).trash" }
    static let inboxTrashSection = "filer.inbox.section.trash.move"
    static let inspectorTrash = "filer.inspector.trash"
    static let trashSheet = "filer.trash.sheet"
    static let trashAgree = "filer.trash.agree"
    static let trashConfirm = "filer.trash.confirm"
    static let trashCancel = "filer.trash.cancel"
    static let trashTurnOff = "filer.trash.off"
    static let trashFooter = "filer.trash.footer"
    static func inboxSectionMore(_ id: String) -> String { "filer.inbox.section.\(id).more" }
    static func inboxRow(_ id: Int64) -> String { "filer.inbox.row.\(id)" }
    static func inboxRowBox(_ id: Int64) -> String { "filer.inbox.row.\(id).box" }
    static func rule(_ id: String) -> String { "filer.rule.\(id)" }
    static func ruleSwitch(_ id: String) -> String { "filer.rule.\(id).switch" }
    static func ruleFolder(_ id: String) -> String { "filer.rule.\(id).folder" }
    static func ruleMore(_ id: String) -> String { "filer.rule.\(id).more" }
    static func rulesChoice(_ group: String, _ value: String) -> String { "filer.rules.\(group).\(value)" }
    static func folder(_ id: String) -> String { "filer.folder.\(id)" }
    static func folderPause(_ id: String) -> String { "filer.folder.\(id).pause" }
    static func folderRemove(_ id: String) -> String { "filer.folder.\(id).remove" }
    static func folderStatus(_ id: String) -> String { "filer.folder.\(id).status" }
    static func folderFiles(_ id: String) -> String { "filer.folder.\(id).files" }
    static func folderAgain(_ id: String) -> String { "filer.folder.\(id).again" }
    static func libraryRow(_ id: Int64) -> String { "filer.library.row.\(id)" }
    static func devFile(_ index: Int) -> String { "filer.dev.file.\(index)" }

    /// Everything the proof kit expects on screen once the window is up, in a stable order. The kit asserts every one of these is
    /// present and names the first one missing.
    static var expectedWhenOpen: [String] {
        [sidebar, title, status, dropWell, settings] + FilerPage.sidebarOrder.map(\.navID)
    }
}

enum FilerStrings {
    static var windowTitle: String { LuskoToolWords.text("Filer") }
    /// One honest line for every page while the engine is not built: nothing is being read, nothing will move.
    static var notReadingYet: String { LuskoToolWords.text("Filer is not reading files yet. Nothing has moved.") }
    /// What the provider section says with AI off, on Filer's own pages.
    static var aiOff: String { LuskoToolWords.text("AI is off. Filer lists your files by name and reads nothing.") }
    /// Under Strike's model in the provider list.
    static func strikeNote(readsPictures: Bool) -> String {
        let pictures = readsPictures
            ? LuskoToolWords.text("The on-device model can read pictures, so Filer shows it a picture itself (cut down to a small size, one at a time) along with the text Filer finds in it here.")
            : LuskoToolWords.text("The on-device model reads text only, so a picture is read from the text Filer finds in it here. Choose Qwen3.5 4B or Ornith in Lusko settings, AI Models, to have it look at the picture.")
        return String(format: LuskoToolWords.text("Strike's own model, on this Mac: nothing leaves it. %@ It takes fewer, shorter files per request, so it is slower than a hosted model."), "\(pictures)")
    }
    /// The line once folders are watched, while nothing is being read. It says who can move a file, because that is the first thing to know.
    static func listingLine(autoFolders: Int) -> String {
        let moves = autoFolders == 0 ? LuskoToolWords.text("Nothing moves until you say.") : (autoFolders == 1 ? LuskoToolWords.text("Auto is on for 1 folder.") : String(format: LuskoToolWords.text("Auto is on for %@ folders."), "\(autoFolders.formatted())"))
        return String(format: LuskoToolWords.text("Filer describes these files so you can find them. %@"), "\(moves)")
    }
    static var addFolder: String { LuskoToolWords.text("Add Folder") }
    static var pauseAll: String { LuskoToolWords.text("Pause All") }
    static var resumeAll: String { LuskoToolWords.text("Resume All") }
    static var stopWatching: String { LuskoToolWords.text("Stop Watching") }
    static var confirmTitle: String { LuskoToolWords.text("Add this folder?") }
    static var confirmSentReading: String { LuskoToolWords.text("Filer reads each file here on this Mac first, then sends only what it read to the provider, to describe the file. Nothing is moved or changed.") }
    static var confirmSentNone: String { LuskoToolWords.text("Nothing is sent anywhere until you choose a provider.") }
    static var proposeTick: String { LuskoToolWords.text("Also propose places for the files here") }
    static var proposeHelp: String { LuskoToolWords.text("They land in Inbox with a proposed name and place. Nothing moves.") }
    static var setUpProvider: String { LuskoToolWords.text("Set up a provider") }
    static func reads(_ n: Int, capped: Bool) -> String { String(format: capped ? LuskoToolWords.text("Filer will read up to %@.") : LuskoToolWords.text("Filer will read %@."), FilerBenchLook.plural(n, "file")) }

    /// "just now", "2 minutes ago": when Filer last saw a file arrive.
    static func lastFile(_ date: Date, now: Date = Date()) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 10 { return LuskoToolWords.text("Last file seen just now") }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = LuskoToolWords.locale()
        formatter.unitsStyle = .full
        formatter.dateTimeStyle = .named
        return LuskoToolWords.text("Last file seen ") + formatter.localizedString(for: date, relativeTo: now)
    }
    static var noWatchedActivity: String { LuskoToolWords.text("Nothing has been filed yet.") }
    static func filesInLibrary(_ n: Int) -> String { n == 1 ? LuskoToolWords.text("1 file in Library") : String(format: LuskoToolWords.text("%@ files in Library"), "\(n.formatted())") }
    static func countOfFiles(_ n: Int, capped: Bool) -> String {
        "\(capped ? LuskoToolWords.text("More than ") : "")\(LuskoToolWords.counted(n, one: "file", many: "files"))"
    }
    static func confirmCount(_ n: Int, capped: Bool, name: String) -> String {
        String(format: capped ? LuskoToolWords.text("More than %@ in %@, including its subfolders.") : LuskoToolWords.text("%@ in %@, including its subfolders."), FilerBenchLook.plural(n, "file"), name)
    }
    static var dropWellTitle: String { LuskoToolWords.text("Drop files or a folder") }
    static var dropWellHelp: String { LuskoToolWords.text("Drop files here and Filer reads them first. They wait in Inbox for you.") }
    static var settingsLabel: String { LuskoToolWords.text("Filer settings") }
    static var noFileSelected: String { LuskoToolWords.text("No file selected") }
    static var showHideDetails: String { LuskoToolWords.text("Show or hide details") }
    static var nothingProposed: String { LuskoToolWords.text("Nothing proposed") }
    static var chooseFolder: String { LuskoToolWords.text("Choose Folder") }
    static var chooseEllipsis: String { LuskoToolWords.text("Choose…") }
    static var chooseFolderMessage: String { LuskoToolWords.text("Choose the folder for this rule.") }
    static var chooseArchiveMessage: String { LuskoToolWords.text("Choose where Archive keeps its dated folders.") }
    static var choosePlaceMessage: String { LuskoToolWords.text("Choose a folder Filer may suggest for files no rule covers. Nothing moves until you approve.") }
    static var chooseDestinationMessage: String { LuskoToolWords.text("Choose where this file would go. Nothing moves until you approve.") }
    static func devChosen(_ count: Int) -> String { "Dev: \(count) file\(count == 1 ? "" : "s") handed over. Reading starts when it is dropped on the well." }
}
