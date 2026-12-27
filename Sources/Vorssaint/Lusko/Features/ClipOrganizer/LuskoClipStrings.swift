// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, Q2: the user-visible strings. English only, ours, written fresh. Pure.

import Foundation

enum LuskoClipStrings {
    static let title = "Clipboard Organizer"
    static let summary = "Keeps far more clipboard history than the built-in list, sorts it into columns by what it is, and lets you keep favourites in permanent collections. Everything stays on this Mac. It reads only what Clipboard History has already captured, so ignored apps, concealed copies and the sensitive-text filter apply as they do there."

    static let open = "Open Organizer"
    static let opensWithShortcut = "Clipboard shortcut opens Organizer"
    static let opensWithShortcutNote = "Off opens Clipboard History's own window instead."
    static let storeUnavailable = "The Organizer's database could not be opened, so the shortcut opens Clipboard History instead."
    static let storeNewer = "The Organizer's database was made by a newer version of Lusko and was left alone, so the shortcut opens Clipboard History instead."
    static let storeUpgradeFailed = "The Organizer's database could not be upgraded, so it was left exactly as it was and the shortcut opens Clipboard History instead. Lusko will try again the next time it starts."
    static let storeOpening = "Opening the Organizer's database…"
    static let storeUnreadableMoved = "The Organizer's database could not be read. It was kept aside and a new one started."

    static let historyItems = "Items in History"
    static let databaseSize = "Database size"
    static let limitLabel = "Items kept"
    static let keepFormatting = "Keep formatting"
    static let keepFormattingNote = "Stores the formatting (RTF and HTML) of text you copy, so Return pastes it formatted and Option-Return pastes plain text. The markup is only kept and handed back, never opened or loaded."
    static let richBudgetLabel = "Formatting kept, at most"
    static let richBudgetNote = "When stored formatting passes this size, the oldest is dropped first. The text of those items stays, and pinned items and items in collections keep theirs."
    static let removeFormatting = "Remove stored formatting…"
    static let removeFormattingTitle = "Remove all stored formatting?"
    static func removeFormattingBody(payloads: Int) -> String {
        "This removes the stored formatting of \(payloads) item\(payloads == 1 ? "" : "s"), pinned items and items in collections too. The text of every item stays, and Return pastes it as plain text until it is copied again."
    }
    static let removeFormattingConfirm = "Remove formatting"
    static func formattingRemovedNote(_ count: Int) -> String { "Removed the formatting of \(count) item\(count == 1 ? "" : "s") from the database. Backups and free disk space may still hold old copies." }
    static let formattedMark = "Formatted text, shown here as plain text."
    static let limitNote = "Independent of Clipboard History's own limit. Pinned items and items in collections are never trimmed by it."
    static let eraseEverything = "Erase everything…"
    static let eraseTitle = "Erase everything the Organizer keeps?"
    static func eraseBody(items: Int, collections: Int) -> String {
        "This removes \(items) item\(items == 1 ? "" : "s") from the Organizer's database, pinned items and items in collections too. Your \(collections) collection name\(collections == 1 ? "" : "s") stay. Clipboard History's own list, pinned items included, is emptied too."
    }
    static let erase = "Erase"
    static let cancel = "Cancel"
    static let removedNote = "Removed from the database. Backups and free disk space may still hold old copies, so this is not a secure erase."
    static let storedLocally = "Stored locally, readable by anything that can read your files; FileVault is the only encryption. It holds many more items than the built-in list."
    static let uninstallNote = "Uninstalling keeps the database, unopened. A single item deleted from History while the Organizer is uninstalled may remain here until it is cleared or ages out."

    static let missingHistoryNotInstalled = "Clipboard History is not installed."
    static let missingCaptureOff = "Clipboard History capture is off, so nothing new is recorded."
    static let missingShortcutOff = "The Clipboard History shortcut is off."
    static let missingShortcutNotRegistered = "The Clipboard History shortcut could not be registered; another app may hold it."
    static let missingOpensWithShortcutOff = "The shortcut opens Clipboard History's own window."
    static let openClipboardSettings = "Open Clipboard settings"

    /// The line for a shortcut that did not register: it names the Lusko feature that holds the key when one does, and only
    /// otherwise blames "another app".
    static func notRegisteredLine(holder: String?) -> String {
        guard let holder else { return missingShortcutNotRegistered }
        return "The Clipboard History shortcut could not be registered; \(holder) already uses it."
    }

    static func missingLine(_ missing: LuskoClipDependency.Missing,
                            holder: String? = LuskoShortcutOwners.holder(
                                of: GlobalShortcut.saved(for: DefaultsKey.clipboardHistoryShortcut, fallback: .clipboardDefault))) -> String {
        switch missing {
        case .historyNotInstalled: return missingHistoryNotInstalled
        case .captureOff: return missingCaptureOff
        case .shortcutOff: return missingShortcutOff
        case .shortcutNotRegistered: return notRegisteredLine(holder: holder)
        case .opensWithShortcutOff: return missingOpensWithShortcutOff
        }
    }

    static func itemCount(_ count: Int) -> String { "\(count.formatted()) item\(count == 1 ? "" : "s")" }

    // MARK: Browser and adding (Q4)

    static func columnTitle(_ column: LuskoClipBrowserColumn) -> String {
        switch column {
        case .history: return "History"
        case .text: return "Text"
        case .code: return "Code"
        case .link: return "Links"
        case .file: return "Files"
        case .media: return "Media"
        case .color: return "Colors"
        }
    }

    static let sidebarHistory = "History"
    /// The first tab of a place that is not History: everything in it, whatever its column.
    static let columnAll = "All"
    static let collectionsHeading = "Collections"
    static let newCollection = "New collection"
    static let newSnippet = "New snippet"
    static let renameCollection = "Rename"
    static let deleteCollection = "Delete collection"
    static let addItems = "Add items…"
    static let keepOpen = "Keep open"
    static let titleField = "Name"
    static let save = "Save"
    static let clearHistory = "Clear history…"
    static let clearConfirm = "Clear history"
    static let nothingToClear = "Nothing to clear."
    static func clearTitle(_ count: Int) -> String { "Clear \(count) item\(count == 1 ? "" : "s") from History?" }
    static func clearBody(keptInCollections: Int, pinned: Int) -> String {
        var kept: [String] = []
        if pinned > 0 { kept.append("\(pinned) pinned") }
        if keptInCollections > 0 { kept.append("\(keptInCollections) in collections") }
        let tail = kept.isEmpty ? "Anything copied since the list was counted stays." : "Kept: \(kept.joined(separator: ", ")). Anything copied since the list was counted stays too."
        return "This cannot be undone. " + tail
    }
    static func cleared(deleted: Int, keptInCollections: Int, pinned: Int) -> String {
        var text = "Cleared \(deleted) item\(deleted == 1 ? "" : "s")."
        if keptInCollections > 0 { text += " \(keptInCollections) kept in collections." }
        if pinned > 0 { text += " \(pinned) pinned kept." }
        return text
    }
    static let missingFile = "File not found"
    static let openACollectionFirst = "Open a collection first."
    static let filePickerPrompt = "Add"
    static let filingPlaceholder = "Type to filter, or a new name to create"
    static func filingCreate(_ name: String) -> String { "Create “\(name)”" }
    static func filed(_ count: Int, in name: String) -> String {
        count == 0 ? "Nothing was filed." : "Filed \(count) item\(count == 1 ? "" : "s") in \(name)."
    }
    static func deleteCollectionTitle(_ name: String) -> String { "Delete “\(name)”?" }
    static func deleteCollectionBody(onlyHere: Int) -> String {
        onlyHere == 0 ? "Every item in it is also somewhere else, so nothing is lost."
            : "\(onlyHere) item\(onlyHere == 1 ? "" : "s") exist only in this collection and will be removed with it."
    }

    static func addProgress(done: Int, total: Int) -> String { "Adding \(done) of \(total)…" }

    /// "Added 18, 2 already here, 1 skipped": the parts that are zero are left out, except the first.
    static func addSummary(added: Int, alreadyHere: Int, skipped: Int) -> String {
        var parts = ["Added \(added)"]
        if alreadyHere > 0 { parts.append("\(alreadyHere) already here") }
        if skipped > 0 { parts.append("\(skipped) skipped") }
        return parts.joined(separator: ", ")
    }

    // MARK: The window (Q6)

    static func search(in place: String) -> String { "Search \(place)" }
    static let ageNow = "Now"
    static let ageYesterday = "Yesterday"
    static let imageLabel = "Image"
    static func fileCount(_ count: Int) -> String { "\(count) files" }
    static func textSize(characters: String) -> String { "\(characters) characters" }
    static func textSize(characters: String, lines: String) -> String { "\(characters) characters, \(lines) lines" }

    static let paste = "Paste"
    static let pastePlain = "Paste as plain text"
    static let copy = "Copy"
    static let pin = "Pin"
    static let unpin = "Unpin"
    static let delete = "Delete"
    static let removeFromCollection = "Remove from collection"
    static let addToCollection = "Add to collection…"
    static let moveToColumn = "Move to column"
    /// A Code row's menu item that moves it to Text (R11).
    static let treatAsText = "Treat as text"
    static let columnAutomatic = "Automatic"
    static let editItem = "Edit…"
    static let preview = "Preview"
    static let closeWindow = "Close"
    static let moreActions = "More"
    static let addMenu = "Add"
    static let clearSearch = "Clear search"
    static let settings = "Organizer settings…"
    static let formattedTag = "Formatted"
    static let formattedHelp = "Keeps its formatting: Return pastes it formatted, Option-Return pastes plain text."
    static let missingTag = "Missing"
    static let newTag = "New"
    static func pasteSelection(_ count: Int) -> String { "Paste \(count) items" }
    static func proposalTag(_ name: String) -> String { "→ \(name)" }
    static func placeAndReason(_ place: String, _ reason: String) -> String { "\(place): \(reason)" }

    static let detailFrom = "From"
    static let detailCopied = "Copied"
    static let detailTimes = "Times copied"
    static let detailSize = "Size"
    static let detailIn = "In"

    static func dateDetail(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }

    static func emptyCollection(_ name: String) -> String { "Nothing in \(name) yet. Drop something here, or press Command-N for a snippet." }
    static let noCollections = "No collections yet."
    static func dropOnWindow(_ place: String) -> String { "Drop to add to \(place)" }
    static let importing = "Bringing in your clipboard history…"
    static let turnOnCapture = "Turn on"
    static func writeFailures(_ count: Int) -> String {
        "\(count) change\(count == 1 ? "" : "s") could not be saved to the database. Clipboard History still has them, and they are picked up at the next start."
    }
    static func problem(_ problem: LuskoClipProblem) -> String {
        switch problem.kind {
        case .clear: return "The Clear you confirmed earlier could not be applied (\(problem.detail)). It is kept, and is tried again at the next start."
        case .importing: return "Your clipboard history could not be brought in completely (\(problem.detail)). Clipboard History still has it, and it is picked up at the next start."
        case .write: return writeFailures(1)
        case .upgrade: return storeUpgradeFailed + " (\(problem.detail))"
        }
    }
    static func filingTitle(_ count: Int) -> String { count == 1 ? "Add to collection" : "Add \(count) items to collection" }
    static let filingNone = "No collections yet. Type a name to create one."
    static let newCollectionTitle = "New collection"
    static let renameCollectionTitle = "Rename collection"
    static let newSnippetTitle = "New snippet"
    static let editSnippetTitle = "Edit item"
    static let snippetTextField = "Text to paste"
    static let snippetHint = "Command-Return saves."

    // MARK: The panel (R5)

    static let searchPlaceholder = "Search"
    static let emptyPanel = "Copy something to start."
    static let nothingMatches = "Nothing matches."
    static func itemsCount(_ count: Int) -> String { "\(count.formatted()) Items" }
    static let clearColumn = "Clear"
    static func clearColumnTitle(_ count: Int, column: String) -> String { "Delete \(count.formatted()) item\(count == 1 ? "" : "s") from \(column)?" }
    static func clearColumnBody(keptInCollections: Int, pinned: Int) -> String {
        var kept: [String] = []
        if pinned > 0 { kept.append("\(pinned) pinned") }
        if keptInCollections > 0 { kept.append("\(keptInCollections) in collections") }
        return kept.isEmpty ? "This cannot be undone." : "This cannot be undone. Kept: \(kept.joined(separator: ", "))."
    }
    static let clearColumnConfirm = "Delete"
    static let hideHistory = "Hide History"
    static let pinsHeading = "Pins"
    static let showPins = "Show pins"
    static let hidePins = "Hide pins"
    static let showAsList = "Show as a list"
    static let showAsGrid = "Show as a grid"
    static let addLabel = "Add Label"
    static let editLabel = "Edit Label"
    static let labelPlaceholder = "Label"
    static func moreLinks(_ count: Int) -> String { "+\(count.formatted())" }
    static let showHistory = "Show History"
    static let keepPanelOpen = "Keep the panel open"
    static let letPanelClose = "Let the panel close"
    static func clearScope(_ name: String) -> String { "Leave \(name)" }
    static let viewColumns = "Column View"
    static let viewTabs = "Tab View"
    static let viewCompact = "Compact View"
    static func batchCount(_ count: Int) -> String { "\(count.formatted()) selected" }
    static let batchPaste = "Paste"
    static let batchCopy = "Copy"
    static let batchPin = "Pin"
    static let batchFile = "File"
    static let batchDelete = "Delete"
    static let batchClear = "Clear selection"

    // MARK: AI in the window (Q6, §8.5)

    static let readyToReview = "Ready to review"
    static func readyToReviewCount(_ count: Int) -> String { "Ready to review (\(count))" }
    static let reviewEmpty = "Nothing to review."
    static func reviewHeadline(_ count: Int) -> String { "\(count) item\(count == 1 ? " is" : "s are") ready to file." }
    static let reviewOnlyFiledHeadline = "Nothing is waiting. These were filed for you."
    static let acceptAll = "Accept all"
    static let dismissAll = "Dismiss all"
    static let accept = "Accept"
    static let dismiss = "Dismiss"
    static func acceptGroup(_ count: Int) -> String { "Accept \(count)" }
    static let filedHeading = "Filed automatically"
    static let filedNote = "These expire with History unless you keep them."
    static let keepAll = "Keep all"
    static let undoAll = "Undo all"
    static let keep = "Keep"
    static let undo = "Undo"
    static let organizeRecent = "Organize recent items"
    static let suggesting = "Looking for a place for these…"
    static func suggestions(_ outcome: LuskoClipAIOutcome) -> String {
        if let blocked = outcome.blocked { return blocked }
        if let failure = outcome.failure { return failure }
        if outcome.capReached, outcome.sent == 0 { return "Today's limit is reached, so nothing was sent." }
        if outcome.sent == 0 { return "Nothing here can be sent." }
        let found = outcome.proposed + outcome.filed
        return found == 0 ? "No suggestions for these." : "\(found) suggestion\(found == 1 ? "" : "s") ready."
    }
    static func aiPaused(_ reason: String?) -> String {
        ["Background suggestions paused after three failures.", reason].compactMap { $0 }.joined(separator: " ")
    }
    static let aiTryAgain = "Try again"
    static let neverSendToAI = "Never send this item to AI"
    static let keepOutOfAI = "Keep this collection out of AI"
    static let collectionHint = "Describe this collection for AI…"
    static let collectionHintTitle = "What belongs here?"
    static let collectionHintField = "For example: bills and receipts from suppliers"

    // MARK: Settings (Q6, §12.3)

    static let settingsStorage = "Storage"
    static let cleanLinks = "Strip link trackers on paste"
    static let cleanLinksNote = "A link row shows the address that Return pastes, without tracking parameters such as utm_source. Option-Return pastes the other version. The rules are the URL Cleaner's, and what is stored is not changed."
    static let settingsAI = "AI"
    static let settingsCollections = "Collections"
    static let imageBudgetLabel = "Images kept, at most"
    static let imageBudgetNote = "When images pass this size, the oldest go first. Pinned items and items in collections stay."
    static let exportCollections = "Export collections…"
    static let importCollections = "Import collections…"
    static let collectionsNote = "Export writes your collections and snippets to a file you can keep or move to another Mac. It holds their text and file paths, not images or formatting."
    static func exported(_ name: String) -> String { "Exported to \(name)." }
    static func imported(_ result: LuskoClipImportedCollections) -> String {
        "Imported \(result.collections) collection\(result.collections == 1 ? "" : "s") with \(result.items) item\(result.items == 1 ? "" : "s")."
    }
    static let exportFailed = "The collections could not be written to that file."
    static let importFailed = "That file could not be read as exported collections."
    static let importTooLarge = "That file is too large to be exported collections."
    static let importNotRunning = "Nothing was imported: the Clipboard Organizer is not running. Turn it on, then try again."
    static func importFailedBecause(_ reason: String) -> String { "Nothing was imported. \(reason)" }
    static let exportFileName = "Clipboard Organizer collections.json"

    static let aiToggle = "Suggest collections with AI"
    static let aiOffNote = "Off. Nothing is sent anywhere, and your clipboard stays on this Mac."
    static let aiOnNote = "Only text and link addresses are sent, cut to the length below. Images, files, colors, formatting and anything that looks like a secret never are."
    static let aiProvider = "Provider"
    static let aiNoProvider = "Choose one"
    static func aiConsented(_ destination: String) -> String { "You agreed to send copied text to \(destination)." }
    static let aiConsentVoid = "This provider's address changed, so it needs your agreement again."
    static let aiConsentButton = "Agree to send copied text…"
    static let aiConsentTitle = "Send copied text to this provider?"
    static func aiConsentBody(provider: String, destination: String) -> String {
        "To suggest collections, the Organizer sends the text of items you copy to \(provider) at \(destination). Secrets, password managers and apps you exclude are left out. Nothing is sent until you agree, and you are asked again if the address changes."
    }
    static let aiConsentClaudeBody = "The Organizer starts Claude Code on this Mac with your own login. The text of items you copy is sent to Anthropic under your account. Nothing is sent until you agree."
    static let aiAgree = "Agree"
    static let aiRevoke = "Revoke"
    static func aiStrikeNote(readsPictures: Bool) -> String {
        let pictures = readsPictures
            ? "The on-device model can read pictures, so a picture you copy is shown to it too (cut down to a small size, one at a time)."
            : "The on-device model reads text only, so pictures you copy are not sent to it. Choose Qwen3.5 4B or Ornith in Lusko settings, AI Models, to have it look at them."
        return "Strike's own model, on this Mac: nothing leaves it. \(pictures) Large batches of text go in small pieces (3 items, 600 characters each), so it is slower than a hosted model."
    }
    static let aiLocalNote = "This provider runs on this Mac, so nothing leaves it."
    static let aiBackground = "Run on its own"
    static let aiBackgroundNote = "One minute after your last copy, new items are looked at. Off: only when you ask, from the window's More menu."
    static let aiAutoFile = "File confident suggestions without asking"
    static let aiAutoFileNote = "Items filed this way can be undone, and they still expire with History until you keep them. A new collection is never made on its own."
    static let aiConfidence = "Confidence needed"
    static let aiDailyCap = "Items sent per day, at most"
    static let aiMaxChars = "Text sent per item, at most"
    static func aiCharacters(_ count: Int) -> String { "\(count.formatted()) characters" }
    static let aiConfigUnreadable = "The clipboardOrganizer section of config.json could not be read, so AI stays off here. Fix or remove it to change these."
    static let aiSaveFailed = "config.json could not be saved."

    static func addRefused(_ refusal: LuskoClipAddRefusal) -> String {
        switch refusal {
        case .concealed: return "Nothing was added: the drag is marked as secret, so it is treated the way a secret copy is."
        case .tooMany(let count): return "Nothing was added: \(count) items is more than the limit of \(LuskoClipAdd.maxItems) at a time."
        case .generalPasteboard: return "Nothing was added: only a drop or the file picker can add items."
        case .nothingToAdd: return "Nothing to add."
        case .filePromisesOnly: return "Nothing was added: these items are not files yet, as with a Mail attachment or a Photos picture. Save them to a folder first, then drag the saved files here."
        case .unreadable: return "Nothing was added: the drag could not be checked for a secret mark, so it was treated as one."
        }
    }
}
