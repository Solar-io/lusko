// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleaner's window, the words, in every language the app speaks. English and the type; the other languages are in
// LuskoCleanerStrings+Languages.swift. Words Cleaner already had stay in LuskoCleanupStrings. TEST-LINKED.
//
// A string with "|" holds one form per count, picked by `form`: one|many, or one|few|many in Russian and Ukrainian.
// `**` marks the bold part of a sentence.

import Foundation

struct LuskoCleanerStrings: Sendable {
    let overview: String
    let cleanUp: String
    let yourFiles: String
    let developer: String
    let apps: String
    let automatic: String
    let junk: String
    let trash: String
    let large: String
    let largeShort: String
    let duplicates: String
    let photos: String
    let screenshots: String
    let backups: String
    let leftovers: String
    let installers: String
    let projects: String
    let browsers: String
    let uninstall: String
    let startup: String
    let diskUsage: String
    let schedule: String
    let whatsApp: String
    let options: String
    let undo: String
    let lastCleanup: String
    let earlierCleanups: String
    let locked: String

    let tagSafe: String
    let tagPermanent: String
    let tagLook: String
    let tagLow: String
    let tagSynced: String
    let tagSuggested: String
    let tagAllowed: String
    let tagUsed: String
    let tagBuilt: String
    let tagLocked: String

    let nItems: String
    let nFiles: String
    let nCopies: String
    let nPhotos: String
    let nScreenshots: String
    let nBackups: String
    let nApps: String
    let nGroups: String
    let nDays: String
    let nWeeks: String
    let nMonths: String
    let nYears: String
    let yearsShort: String
    let monthsShort: String
    let units: String
    let pair: String

    let scan: String
    let scanMac: String
    let scanAgain: String
    let scanNote: String
    let finds: String
    let leaves: String
    let ticks: String
    let waitingTurn: String
    let checkingFirst: String
    let openReady: String
    let filesChecked: String
    let comparedOf: String
    let stopHere: String
    let cancel: String
    let stopKeeps: String
    let nextUp: String
    let open: String
    let safeNow: String
    let notScanned: String

    let junkStart: String
    let junkFinds: String
    let junkLeaves: String
    let junkTicks: String
    let junkNow: String
    let junkNothing: String
    let trashStart: String
    let trashFinds: String
    let trashLeaves: String
    let trashTicks: String
    let trashNow: String
    let trashNothing: String
    let largeStart: String
    let largeFinds: String
    let largeLeaves: String
    let largeTicks: String
    let largeNow: String
    let largeNothing: String
    let duplicatesStart: String
    let duplicatesFinds: String
    let duplicatesLeaves: String
    let duplicatesTicks: String
    let duplicatesNow: String
    let duplicatesNothing: String
    let photosStart: String
    let photosFinds: String
    let photosLeaves: String
    let photosTicks: String
    let photosNow: String
    let photosNothing: String
    let screenshotsStart: String
    let screenshotsFinds: String
    let screenshotsLeaves: String
    let screenshotsTicks: String
    let screenshotsNow: String
    let screenshotsNothing: String
    let backupsStart: String
    let backupsFinds: String
    let backupsLeaves: String
    let backupsTicks: String
    let backupsNow: String
    let backupsNothing: String
    let leftoversStart: String
    let leftoversFinds: String
    let leftoversLeaves: String
    let leftoversTicks: String
    let leftoversNow: String
    let leftoversNothing: String

    let ticked: String
    let nothingTicked: String
    let review: String
    let reviewSize: String
    let moveQuestion: String
    let moveLeftovers: String
    let untickKeep: String
    let back: String
    let syncedNote: String
    let backupNote: String
    let leftoverNote: String
    let copyStays: String
    let photoStays: String
    let undoNote: String
    let eraseQuestion: String
    let eraseText: String
    let eraseButton: String
    let keepEverything: String
    let undoStops: String
    let undoStopsText: String
    let notSure: String
    let openInFinder: String
    let showInFinder: String
    let moving: String
    let erasing: String
    let progressOf: String

    let moved: String
    let stayed: String
    let freeAgain: String
    let emptyToFree: String
    let freeOnceEmpty: String
    let freeNow: String
    let freeAmount: String
    let upFrom: String
    let inUse: String
    let inTrash: String
    let justFreed: String
    let free: String
    let freeBefore: String
    let worthLook: String
    let safeToClean: String

    let startTitle: String
    let freeOf: String
    let isLow: String
    let reviewFirst: String
    let junkCell: String
    let filesCell: String
    let appsCell: String
    let backupsCell: String
    let autoOff: String
    let autoRuns: String
    let lastFreed: String
    let change: String
    let tidy: String
    let headline: String
    let headlineSafe: String
    let headlineLook: String
    let headlineOther: String
    let headlineOtherLook: String
    let looking: String
    let foundSoFar: String
    let checking: String
    let stepOf: String
    let cancelScan: String
    let appsRebuild: String
    let reviewAndClean: String
    let seeEvery: String
    let allClean: String
    let buildsUp: String
    let onSchedule: String
    let filling: String
    let biggestFirst: String
    let lookingNow: String
    let waiting: String
    let needsAccess: String
    let nothingLeft: String
    let diskOf: String
    let sayBackups: String
    let sayLarge: String
    let sayTrash: String
    let sayDuplicates: String
    let sayLeftovers: String
    let sayPhotos: String
    let sayScreenshots: String

    let junkHeader: String
    let caches: String
    let cachesText: String
    let dev: String
    let devText: String
    let logs: String
    let logsText: String
    let orphans: String
    let orphansText: String
    let other: String
    let otherText: String
    let offUntil: String
    let tickAllOf: String
    let hiddenByRules: String
    let seeRules: String

    let trashHeader: String
    let trashUndo: String
    let everythingElse: String
    let trashWarn: String
    let trashLook: String
    let emptyTrash: String

    let largeHeader: String
    let all: String
    let huge: String
    let old: String
    let show: String
    let untouchedFor: String
    let under6: String
    let to12: String
    let to24: String
    let over24: String
    let untouched: String
    let datesNote: String
    let noMatch: String

    let duplicatesHeader: String
    let tickEvery: String
    let tickExtras: String
    let goOf: String
    let identical: String
    let each: String
    let stays: String
    let goes: String

    let photosHeader: String
    let withinSeconds: String
    let withinMinutes: String
    let keepSuggested: String
    let viewLarge: String
    let closePicture: String
    let trashLockedTitle: String
    let trashLockedNote: String
    let emptyUnseen: String
    let emptyUnseenQuestion: String
    let emptyUnseenText: String
    let browsersLockedTitle: String
    let browsersLockedNote: String

    let screenshotsHeader: String
    let notOpenedFor: String
    let tickMonth: String
    let untickMonth: String

    let backupsHeader: String
    let lastBackup: String
    let ageOld: String
    let lockedTitle: String
    let lockedNote: String
    let allowAccess: String
    let restScanned: String

    let leftoversHeader: String
    let tickAll: String
    let untickAll: String
    let leftoversNote: String

    let scheduleTitle: String
    let cleans: String
    let howOften: String
    let day: String
    let time: String
    let off: String
    let daily: String
    let weekly: String
    let everyDay: String
    let everyWeekday: String
    let earlier: String
    let later: String
    let nextCleanup: String
    let lastAutomatic: String
    let freed: String
    let notYet: String
    let tellMe: String
    let tellMeText: String
    let scheduleNote: String
    let couldNotRemove: String

    let waTitle: String
    let waOff: String
    let waFinds: String
    let waCan: String
    let waCanText: String
    let waNever: String
    let waNeverText: String
    let turnOn: String
    let turnOff: String
    let waHeader: String
    let clearOut: String
    let fileInto: String
    let yourRules: String
    let rulesDecide: String
    let everyDayCheck: String
    let nextCheck: String
    let waUndo: String
    let waMoved: String
    let waBack: String
    let waMatch: String
    let onlyFutureText: String
    let onlyFutureButton: String
    let includeText: String
    let includeButton: String
    let fileTitle: String
    let fileText: String
    let fileAuto: String
    let fileAutoText: String
    let folder: String
    let choose: String
    let sortInto: String
    let waitFirst: String
    let sameAgain: String
    let fileNote: String
    let lastFiled: String
    let undoFiling: String
    let fileNow: String

    let optionsTitle: String
    let lookFiles: String
    let lookFilesText: String
    let lookFilesAsk: String
    let listScreenshots: String
    let listScreenshotsText: String
    let offerTrashed: String
    let offerTrashedText: String
    let commandBar: String
    let commandBarText: String
    let macAllows: String
    let fullDisk: String
    let fullDiskOK: String
    let fullDiskNeeded: String
    let threeFolders: String
    let threeFoldersText: String
    let notifications: String
    let notificationsText: String
    let rulesTitle: String
    let rulesText: String
    let lookIn: String
    let leaveOut: String
    let onlyTypes: String
    let leaveTypes: String
    let home: String
    let allTypes: String
    let nothingOut: String
    let addFolder: String
    let add: String
    let remove: String
    let folderHint: String
    let typeHint: String
    let rescan: String
    let resetRules: String

    let undoTitle: String
    let undoText: String
    let backAgain: String
    let undoNone: String
    let undoNoneText: String
    let backToOverview: String

    let panelText: String
    let panelClean: String
    let uninstallApp: String
    let on: String

    static func localized(_ language: AppLanguage) -> LuskoCleanerStrings {
        switch language {
        case .enUS: return .enUS
        case .ptBR: return .ptBR
        case .es: return .es
        case .ru: return .ru
        case .de: return .de
        case .fr: return .fr
        case .it: return .it
        case .ja: return .ja
        case .ko: return .ko
        case .uk: return .uk
        case .zhHans: return .zhHans
        case .zhTW: return .zhTW
        case .zhHK: return .zhHK
        }
    }

    /// The form of a "|" string that goes with `count`.
    static func form(_ forms: String, _ count: Int, _ agreement: CountAgreement) -> String {
        let all = forms.components(separatedBy: "|")
        guard all.count > 1 else { return forms }
        guard agreement == .byLastDigits, all.count > 2 else { return count == 1 ? all[0] : all[all.count - 1] }
        let (ten, hundred) = (count % 10, count % 100)
        if ten == 1, hundred != 11 { return all[0] }
        return (2...4).contains(ten) && !(12...14).contains(hundred) ? all[1] : all[2]
    }

    static let enUS = LuskoCleanerStrings(
        overview: "Overview",
        cleanUp: "Clean up",
        yourFiles: "Your files",
        developer: "Developer",
        apps: "Apps",
        automatic: "Automatic",
        junk: "Junk",
        trash: "Trash",
        large: "Large and old files",
        largeShort: "Large and old",
        duplicates: "Duplicates",
        photos: "Similar photos",
        screenshots: "Screenshots",
        backups: "iPhone backups",
        leftovers: "App leftovers",
        installers: "Installers",
        projects: "Project folders",
        browsers: "Browser data",
        uninstall: "Uninstall",
        startup: "Startup",
        diskUsage: "Disk Usage",
        schedule: "Schedule",
        whatsApp: "WhatsApp files",
        options: "Options",
        undo: "Undo",
        lastCleanup: "Last cleanup",
        earlierCleanups: "Earlier cleanups",
        locked: "Locked",
        tagSafe: "Safe",
        tagPermanent: "Permanent",
        tagLook: "Look first",
        tagLow: "Low",
        tagSynced: "Synced",
        tagSuggested: "Suggested",
        tagAllowed: "Allowed",
        tagUsed: "Used recently",
        tagBuilt: "Built here",
        tagLocked: "Asks for password",
        nItems: "%@ item|%@ items",
        nFiles: "%@ file|%@ files",
        nCopies: "%@ copy|%@ copies",
        nPhotos: "%@ photo|%@ photos",
        nScreenshots: "%@ screenshot|%@ screenshots",
        nBackups: "%@ backup|%@ backups",
        nApps: "%@ app|%@ apps",
        nGroups: "%@ group|%@ groups",
        nDays: "%@ day|%@ days",
        nWeeks: "%@ week|%@ weeks",
        nMonths: "%@ month|%@ months",
        nYears: "%@ year|%@ years",
        yearsShort: "%@ yr",
        monthsShort: "%@ mo",
        units: "KB|MB|GB|TB",
        pair: "%1$@, %2$@",
        scan: "Scan",
        scanMac: "Scan this Mac",
        scanAgain: "Scan again",
        scanNote: "One scan fills every screen. Nothing is removed until you review it.",
        finds: "What it finds",
        leaves: "What it leaves alone",
        ticks: "What is ticked for you",
        waitingTurn: "Waiting its turn",
        checkingFirst: "Checking %@ first.",
        openReady: "You can open any screen that is ready.",
        filesChecked: "%@ file checked.|%@ files checked.",
        comparedOf: "%1$@ of %2$@ compared.",
        stopHere: "Stop here",
        cancel: "Cancel",
        stopKeeps: "Stopping keeps what was found so far.",
        nextUp: "Next: %1$@, %2$@",
        open: "Open",
        safeNow: "Safe to clean now",
        notScanned: "Not scanned yet",
        junkStart: "Clear out files your apps can rebuild",
        junkFinds: "App caches, old logs, Xcode build files, and startup entries whose app is gone.",
        junkLeaves: "Anything apps cannot rebuild. Audio, sign-in and plug-in caches never show up.",
        junkTicks: "The safe part is ticked. Other caches stay off until you tick them.",
        junkNow: "Checking caches, logs and build files",
        junkNothing: "No junk left. Your Mac is tidy.",
        trashStart: "See how much is sitting in the Trash",
        trashFinds: "What you moved to the Trash and have not erased yet.",
        trashLeaves: "The schedule never empties the Trash. Only you can.",
        trashTicks: "Nothing. Emptying asks first, because it cannot be undone.",
        trashNow: "Measuring the Trash",
        trashNothing: "The Trash is empty.",
        largeStart: "Find the files that take the most room",
        largeFinds: "Files of 1 GB or more, and files of 100 MB or more that sat untouched for 6 months.",
        largeLeaves: "Library, Applications, hidden items, the Trash, apps, photo libraries and code projects.",
        largeTicks: "Nothing. Up to 200 files are listed and you pick.",
        largeNow: "Looking through your files",
        largeNothing: "No large or old files found.",
        duplicatesStart: "Find files you have more than once",
        duplicatesFinds: "Files of 1 MB or more that are identical, byte for byte.",
        duplicatesLeaves: "One copy of each always stays. The last one cannot be ticked.",
        duplicatesTicks: "Nothing. One button ticks every extra copy.",
        duplicatesNow: "Comparing files",
        duplicatesNothing: "No duplicate files found.",
        photosStart: "Thin out near-identical shots",
        photosFinds: "Camera photos that look alike and were taken within 10 minutes of each other.",
        photosLeaves: "One of each group always stays. Photo libraries are not opened.",
        photosTicks: "Nothing. They are not identical, so look before you tick.",
        photosNow: "Comparing photos",
        photosNothing: "No similar photos found.",
        screenshotsStart: "Find screenshots you forgot about",
        screenshotsFinds: "Screenshots you have not opened in %@, in the folder macOS saves them to.",
        screenshotsLeaves: "Any you renamed or moved. That was a decision, so they never show up.",
        screenshotsTicks: "Nothing. Tick single ones or a whole month.",
        screenshotsNow: "Looking for old screenshots",
        screenshotsNothing: "No forgotten screenshots found.",
        backupsStart: "Find old iPhone and iPad backups",
        backupsFinds: "iPhone and iPad backups stored on this Mac.",
        backupsLeaves: "Backups in iCloud. They are not on this Mac.",
        backupsTicks: "Nothing. A new backup is made the next time you plug the device in.",
        backupsNow: "Measuring iPhone backups",
        backupsNothing: "No iPhone or iPad backups on this Mac.",
        leftoversStart: "Find what removed apps left behind",
        leftoversFinds: "Files in Library that belong to an app no longer on this Mac.",
        leftoversLeaves: "Files from Apple, and from any maker you still have an app from.",
        leftoversTicks: "Nothing. They are matched by name, so check before you tick.",
        leftoversNow: "Matching files to installed apps",
        leftoversNothing: "No leftovers from removed apps.",
        ticked: "**%1$@** ticked, %2$@",
        nothingTicked: "Nothing is ticked. Pick what can go.",
        review: "Review",
        reviewSize: "Review %@",
        moveQuestion: "Move %@ to the Trash?",
        moveLeftovers: "Move leftovers from %@ app to the Trash?|Move leftovers from %@ apps to the Trash?",
        untickKeep: "Untick anything you want to keep.",
        back: "Back",
        syncedNote: "**%@ is in a synced folder.** Your other devices lose it too.|**%@ are in synced folders.** Your other devices lose them too.",
        backupNote: "A backup in the Trash cannot restore a device. Undo puts it back.",
        leftoverNote: "Matched by name. If you plan to reinstall one of these, untick it.",
        copyStays: "One copy from every group stays.",
        photoStays: "One photo from every group stays.",
        undoNote: "They go to the Trash. Undo puts them back until you empty it.",
        eraseQuestion: "Erase %@ for good?",
        eraseText: "This cannot be undone, and nothing can bring the files back.",
        eraseButton: "Erase %@",
        keepEverything: "Keep everything",
        undoStops: "Undo for your last cleanup stops working.|Undo for your last %@ cleanups stops working.",
        undoStopsText: "%1$@, %2$@, can no longer be put back.",
        notSure: "Not sure? Look through the Trash in Finder first.",
        openInFinder: "Open in Finder",
        showInFinder: "Show in Finder",
        moving: "Moving to the Trash",
        erasing: "Erasing",
        progressOf: "%1$@ of %2$@",
        moved: "%@ moved to the Trash.",
        stayed: "%@ item stayed.|%@ items stayed.",
        freeAgain: "is free again.",
        emptyToFree: "Empty the Trash to free the space",
        freeOnceEmpty: "%@ free once the Trash is empty",
        freeNow: "%@ free now",
        freeAmount: "%@ free",
        upFrom: "up from %@",
        inUse: "In use",
        inTrash: "In the Trash",
        justFreed: "Just freed",
        free: "Free",
        freeBefore: "Free before",
        worthLook: "Worth a look",
        safeToClean: "Safe to clean",
        startTitle: "See what is filling up this Mac",
        freeOf: "free of %@.",
        isLow: "That is low.",
        reviewFirst: "You review everything first.",
        junkCell: "Caches, logs and build files",
        filesCell: "Large, duplicate, similar and forgotten",
        appsCell: "What removed apps left behind",
        backupsCell: "Old copies of your devices",
        autoOff: "Automatic cleanup is **off**.",
        autoRuns: "Automatic cleanup runs **%@**.",
        lastFreed: "The last one moved %@ to the Trash.",
        change: "Change",
        tidy: "Nothing to clean. Your Mac is tidy.",
        headline: "%1$@ is safe to clean. Another %2$@ is worth a look.",
        headlineSafe: "%@ is safe to clean.",
        headlineLook: "Junk is gone. %@ is worth a look.",
        headlineOther: "No safe junk left. %@ of other caches remains.",
        headlineOtherLook: "No safe junk left. %1$@ of other caches remains, and %2$@ is worth a look.",
        looking: "Looking through your Mac",
        foundSoFar: "Found so far",
        checking: "Checking: %@",
        stepOf: "Step %1$@ of %2$@. Open any job that is ready.",
        cancelScan: "Cancel scan",
        appsRebuild: "Your apps rebuild these files.",
        reviewAndClean: "Review and clean",
        seeEvery: "See every file",
        allClean: "All clean.",
        buildsUp: "It builds up again as you use your apps.",
        onSchedule: "Clean it on a schedule",
        filling: "Filling in as it goes",
        biggestFirst: "Worth a look, biggest first",
        lookingNow: "Looking now",
        waiting: "Waiting",
        needsAccess: "Needs Full Disk Access",
        nothingLeft: "Nothing left",
        diskOf: "of %1$@ on %2$@",
        sayBackups: "%1$@, oldest %2$@",
        sayLarge: "%1$@, %2$@ over a year old",
        sayTrash: "Emptying is permanent",
        sayDuplicates: "%@ file with extra copies|%@ files with extra copies",
        sayLeftovers: "From %@ removed app|From %@ removed apps",
        sayPhotos: "%@ group of look-alikes|%@ groups of look-alikes",
        sayScreenshots: "%1$@ not opened in %2$@",
        junkHeader: "ticked and ready. Your apps rebuild these files on their own.",
        caches: "App caches",
        cachesText: "Temporary files apps rebuild on their own.",
        dev: "Developer files",
        devText: "Xcode build and simulator leftovers.",
        logs: "Logs",
        logsText: "Old diagnostic logs.",
        orphans: "Orphaned startup items",
        orphansText: "Login entries for apps that are gone.",
        other: "Other caches",
        otherText: "Nothing breaks. Apps may open slower once, and offline music downloads again.",
        offUntil: "Off until you tick it",
        tickAllOf: "Tick all of %@",
        hiddenByRules: "%@ item is hidden by your rules.|%@ items are hidden by your rules.",
        seeRules: "See the rules",
        trashHeader: "is waiting in the Trash. The space is not free until you empty it.",
        trashUndo: "Your cleanups, %@. Undo still works.",
        everythingElse: "Everything else",
        trashWarn: "Emptying the Trash cannot be undone.",
        trashLook: "Look through it in Finder before you empty it.",
        emptyTrash: "Empty the Trash",
        largeHeader: "in %@ file. Bigger box, bigger file. Stronger color, longer untouched.|in %@ files. Bigger box, bigger file. Stronger color, longer untouched.",
        all: "All",
        huge: "1 GB or more",
        old: "Untouched a year",
        show: "Show",
        untouchedFor: "Untouched for",
        under6: "Under 6 months",
        to12: "6 to 12 months",
        to24: "1 to 2 years",
        over24: "Over 2 years",
        untouched: "Untouched %@",
        datesNote: "Dates are as far as macOS can tell.",
        noMatch: "No files match this filter.",
        duplicatesHeader: "in extra copies of %@ file. One copy of each always stays.|in extra copies of %@ files. One copy of each always stays.",
        tickEvery: "Tick every extra copy",
        tickExtras: "Tick the extras",
        goOf: "%1$@ of %2$@ go",
        identical: "%@ identical copy|%@ identical copies",
        each: "%1$@, %2$@ each",
        stays: "Stays",
        goes: "Goes to the Trash",
        photosHeader: "in %@ group of look-alikes. Click a photo to send it to the Trash or keep it.|in %@ groups of look-alikes. Click a photo to send it to the Trash or keep it.",
        withinSeconds: "within %@ second|within %@ seconds",
        withinMinutes: "within %@ minute|within %@ minutes",
        keepSuggested: "Keep the suggested one",
        viewLarge: "View large",
        closePicture: "Close",
        trashLockedTitle: "Lusko cannot see inside the Trash",
        trashLockedNote: "Finder can empty it for you, or you can open it and empty it there.",
        emptyUnseen: "Empty the Trash…",
        emptyUnseenQuestion: "Empty the Trash for good?",
        emptyUnseenText: "Finder erases everything in it. Undo cannot bring it back.",
        browsersLockedTitle: "Lusko cannot look at your browser data",
        browsersLockedNote: "Allow Full Disk Access in System Settings, Privacy & Security, then reopen Lusko.",
        screenshotsHeader: "in %1$@ you have not opened in %2$@. Ones you renamed or moved are never listed.",
        notOpenedFor: "Not opened for",
        tickMonth: "Tick the month",
        untickMonth: "Untick the month",
        backupsHeader: "in %@. Remove only the ones you no longer need. A new one is made when you plug the device in.",
        lastBackup: "Last backup %@",
        ageOld: "%@ old",
        lockedTitle: "iPhone backups are locked",
        lockedNote: "**Lusko cannot open iPhone backups yet.** They need Full Disk Access. macOS applies it after you reopen Lusko.",
        allowAccess: "Allow access",
        restScanned: "Everything else on this Mac was scanned.",
        leftoversHeader: "left behind by %@ app you removed.|left behind by %@ apps you removed.",
        tickAll: "Tick all",
        untickAll: "Untick all",
        leftoversNote: "Matched by name, so nothing is ticked for you. Planning to reinstall one? Leave it.",
        scheduleTitle: "Let the safe part clean itself",
        cleans: "Cleans **%@**",
        howOften: "How often",
        day: "Day",
        time: "Time",
        off: "Off",
        daily: "Daily",
        weekly: "Weekly",
        everyDay: "every day at %@",
        everyWeekday: "every %1$@ at %2$@",
        earlier: "Earlier",
        later: "Later",
        nextCleanup: "Next cleanup",
        lastAutomatic: "Last automatic cleanup",
        freed: "%@ moved to the Trash",
        notYet: "Not yet",
        tellMe: "Tell me when it is done",
        tellMeText: "A notification with how much was cleared.",
        scheduleNote: "**Only the safe part of Junk.** App caches, logs, developer files and orphaned startup items. It never touches your files, backups or leftovers, and never empties the Trash.",
        couldNotRemove: "%@ item could not be removed.|%@ items could not be removed.",
        waTitle: "Stop WhatsApp filling up Downloads",
        waOff: "Off right now.",
        waFinds: "Files in Downloads that macOS confirms came from WhatsApp.",
        waCan: "What it can do",
        waCanText: "Send them to the Trash after a few days, or file them into a folder.",
        waNever: "What it never reads",
        waNeverText: "Your chats. Only files on this Mac are looked at.",
        turnOn: "Turn on",
        turnOff: "Turn this off",
        waHeader: "in %@ from WhatsApp, all in Downloads.",
        clearOut: "Clear out",
        fileInto: "File into a folder",
        yourRules: "Your rules",
        rulesDecide: "They decide what is ticked.",
        everyDayCheck: "Do this every day",
        nextCheck: "Next check %@",
        waUndo: "They go to the Trash. You can restore them from there in Finder.",
        waMoved: "of WhatsApp files moved to the Trash.",
        waBack: "Back to the list",
        waMatch: "%1$@, %2$@, already match your rules.",
        onlyFutureText: "Leave what is there now and start with the next file.",
        onlyFutureButton: "Only future ones",
        includeText: "The matching files can go to the Trash at the next daily check.",
        includeButton: "Include them",
        fileTitle: "File downloads into a folder",
        fileText: "New WhatsApp files move out of Downloads, and exact repeats are caught.",
        fileAuto: "File them automatically",
        fileAutoText: "WhatsApp may download a moved file again. An identical extra copy is caught.",
        folder: "Folder",
        choose: "Choose",
        sortInto: "Sort into",
        waitFirst: "Wait before moving",
        sameAgain: "Same file downloaded again",
        fileNote: "Files are compared on this Mac only. Nothing is stored or uploaded.",
        lastFiled: "Last filed %1$@: %2$@ moved, %3$@ repeats",
        undoFiling: "Undo last filing",
        fileNow: "File them now",
        optionsTitle: "What the scan looks at",
        lookFiles: "Look through my files",
        lookFilesText: "Large and old files, duplicates, similar photos, installers and project folders.",
        lookFilesAsk: "macOS may ask before Lusko can open Desktop, Documents and Downloads.",
        listScreenshots: "List screenshots",
        listScreenshotsText: "Ones you have not opened for this long.",
        offerTrashed: "Offer to clean up when I trash an app",
        offerTrashedText: "Opens Uninstall when you drag an app to the Trash in Finder.",
        commandBar: "Uninstall from the Command Bar",
        commandBarText: "Find and remove apps from the Lusko search.",
        macAllows: "What macOS allows",
        fullDisk: "Full Disk Access",
        fullDiskOK: "iPhone backups and sandboxed apps can be read.",
        fullDiskNeeded: "Needed for iPhone backups and sandboxed apps. Reopen Lusko after you allow it.",
        threeFolders: "Desktop, Documents and Downloads",
        threeFoldersText: "Needed to look through your files.",
        notifications: "Notifications",
        notificationsText: "Needed to tell you when a cleanup is done.",
        rulesTitle: "Folders and file types",
        rulesText: "Leaving something out always wins.",
        lookIn: "Look in",
        leaveOut: "Leave out",
        onlyTypes: "Only these types",
        leaveTypes: "Leave out these types",
        home: "Home folder",
        allTypes: "All types",
        nothingOut: "Nothing is left out",
        addFolder: "Choose a folder",
        add: "Add",
        remove: "Remove %@",
        folderHint: "or type one, like ~/Movies/*",
        typeHint: "mov or *.zip",
        rescan: "Scan again to use the new rules.",
        resetRules: "Back to the defaults",
        undoTitle: "Put back what a cleanup moved",
        undoText: "Each one works until you empty the Trash.",
        backAgain: "%@ item is back where it was.|%@ items are back where they were.",
        undoNone: "Nothing to undo",
        undoNoneText: "Cleanups are listed here until you empty the Trash.",
        backToOverview: "Back to Overview",
        panelText: "is safe to clean. Another %@ is worth a look.",
        panelClean: "Junk is all clean.",
        uninstallApp: "Uninstall an app",
        on: "On")
}
