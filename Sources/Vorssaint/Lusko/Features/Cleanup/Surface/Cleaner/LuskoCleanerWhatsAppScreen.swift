// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleaner's window, WhatsApp files: what WhatsApp put in Downloads, the rules that decide what is ticked, and the other way
// to deal with them, filing them into a folder. Clearing out goes through the same kind of review as every other job.

import SwiftUI

struct LuskoCleanerWhatsAppScreen: View {
    @EnvironmentObject private var whatsApp: LuskoCleanerWhatsApp
    @EnvironmentObject private var store: LuskoCleanerStore
    @EnvironmentObject private var nav: LuskoCleanerNav
    @EnvironmentObject private var settings: LuskoCleanerSettings
    @Environment(\.cleanerText) private var text

    /// The words the feature already had.
    private var words: WhatsAppDownloadStrings { .localized(text.language) }
    private var filingWords: WhatsAppOrganizerStrings { .localized(text.language) }

    var body: some View {
        // One place that stays while the pages in it change, so arriving happens once.
        ZStack { page }.onAppear { whatsApp.arrive() }
    }

    @ViewBuilder
    private var page: some View {
        if !whatsApp.rules.on {
            off
        } else if whatsApp.tab == .file {
            filing
        } else {
            switch whatsApp.phase {
            case .looking: looking
            case .moving: moving
            case .denied: denied
            case .ready:
                switch whatsApp.step {
                case .list: list
                case .asking: asking
                case .review: review
                case let .result(moved): result(moved)
                }
            }
        }
    }

    private var title: some View { LuskoCleanerTitle(name: text.s.whatsApp, symbol: "message") }

    private var tabs: some View {
        LuskoCleanerSegments(options: LuskoCleanerWhatsApp.Tab.allCases, selection: whatsApp.tab, label: text.s.whatsApp, tall: true) {
            $0 == .clearOut ? text.s.clearOut : text.s.fileInto
        } pick: { whatsApp.tab = $0 }
    }

    private func kind(_ kind: WhatsAppDownloadCategory) -> String {
        switch kind {
        case .image: return words.image
        case .video: return words.video
        case .audio: return words.audio
        case .document: return words.document
        case .archive: return words.archive
        case .other: return words.other
        }
    }

    private func sum(_ files: [LuskoCleanerWhatsApp.File]) -> Int64 { files.reduce(0) { $0 + $1.bytes } }

    // MARK: Off

    private var off: some View {
        let s = text.s
        return LuskoCleanerPage {
            title
        } top: {
            LuskoCleanerHeadline(s.waTitle)
            LuskoCleanerPara(s.waOff)
        } content: {
            LuskoCleanerScroll(spacing: 22) {
                LuskoCleanerThree {
                    LuskoCleanerFact(symbol: "magnifyingglass", title: s.finds, line: s.waFinds)
                    LuskoCleanerFact(symbol: "trash", title: s.waCan, line: s.waCanText)
                    LuskoCleanerFact(symbol: "checkmark.shield", title: s.waNever, line: s.waNeverText)
                }
                LuskoCleanerButton(s.turnOn, kind: .primary, size: .large) { whatsApp.change(rules: { $0.on = true }) }
            }
        }
    }

    // MARK: Looking, moving, no access

    private var looking: some View {
        LuskoCleanerPage {
            title
        } top: {
            HStack(spacing: 12) {
                LuskoCleanerHeadline(text.s.lookingNow)
                LuskoCleanerSpinner().padding(.top, 8)
            }
        } tools: {
            tabs
        } content: {
            EmptyView()
        }
    }

    private var moving: some View {
        LuskoCleanerPage {
            title
        } top: {
            HStack(spacing: 12) {
                LuskoCleanerHeadline(text.s.moving)
                LuskoCleanerSpinner().padding(.top, 8)
            }
        } content: {
            EmptyView()
        }
    }

    private var denied: some View {
        LuskoCleanerPage {
            title
        } top: {
            LuskoCleanerHeadline(text.s.waTitle)
        } tools: {
            tabs
        } content: {
            LuskoCleanerScroll {
                LuskoCleanerNote(symbol: "lock", sentence: words.accessDenied, tone: .warn) {
                    LuskoCleanerButton(text.s.allowAccess, size: .small) { settings.ask(.folders) }
                }
                LuskoCleanerLink(text.s.turnOff) { whatsApp.change(rules: { $0.on = false }) }
            }
        }
    }

    // MARK: The files and the rules

    private var list: some View {
        let s = text.s
        let files = whatsApp.files
        let going = whatsApp.going
        return LuskoCleanerPage {
            title
        } top: {
            if files.isEmpty {
                LuskoCleanerHeadline(words.noFiles)
            } else {
                LuskoCleanerTotal(bytes: sum(files), line: text.fill(s.waHeader, text.count(\.nFiles, files.count)))
            }
        } tools: {
            tabs
        } content: {
            LuskoCleanerScroll {
                LuskoCleanerTwo(sideFirst: files.isEmpty) {
                    if !files.isEmpty { LuskoCleanerRows(data: files) { row($0) } }
                } side: {
                    rules
                }
            }
        } bar: {
            LuskoCleanerSentence(going.isEmpty ? s.nothingTicked : text.fill(s.ticked, text.count(\.nFiles, going.count), text.size(sum(going))))
                .font(.system(size: 14)).foregroundStyle(LuskoTheme.ink2).monospacedDigit()
                .frame(maxWidth: .infinity, alignment: .leading)
            LuskoCleanerButton(words.selectRules) { whatsApp.tickByRules() }.disabled(files.isEmpty)
            LuskoCleanerButton(going.isEmpty ? s.review : text.fill(s.reviewSize, text.size(sum(going))), kind: .primary) {
                whatsApp.review()
            }
            .disabled(going.isEmpty)
        }
    }

    private func row(_ file: LuskoCleanerWhatsApp.File) -> some View {
        LuskoCleanerRow(title: file.name, detail: text.pair(kind(file.kind), text.date(file.date, "MMMd")), bytes: file.bytes,
                        on: file.ticked && !file.kept, canTick: !file.kept, faded: file.kept,
                        tick: { whatsApp.tick($0, file.id) }) {
            LuskoCleanerExtension(name: file.name)
        } extra: {
            LuskoCleanerButton(file.kept ? words.manageAgain : words.keep, size: .small) { whatsApp.keep(!file.kept, file.id) }
                .accessibilityLabel("\(file.kept ? words.manageAgain : words.keep), \(file.name)")
        }
        .contextMenu { Button(text.s.showInFinder) { whatsApp.live?.reveal(file.id) } }
    }

    private var rules: some View {
        let s = text.s
        let rules = whatsApp.rules
        return VStack(alignment: .leading, spacing: 0) {
            LuskoCleanerSetting(title: s.yourRules, detail: s.rulesDecide) { EmptyView() }
            LuskoCleanerRule()
            LuskoCleanerSetting(title: words.retention) {
                LuskoCleanerPick(options: WhatsAppDownloadSupport.allowedRetentionDays, selection: rules.keepDays,
                                 label: words.retention) { text.count(\.nDays, $0) } pick: { days in
                    whatsApp.change(rules: { $0.keepDays = days })
                }
            }
            LuskoCleanerRule()
            kinds(rules.kinds) { kinds in whatsApp.change(rules: { $0.kinds = kinds }) }
            LuskoCleanerRule()
            LuskoCleanerSetting(title: s.everyDayCheck, detail: rules.daily
                ? whatsApp.nextCheck.map { text.fill(s.nextCheck, text.moment($0)) } ?? s.on : s.off) {
                LuskoCleanerSwitch(on: rules.daily, label: s.everyDayCheck) { whatsApp.setDaily($0) }
            }
            LuskoCleanerRule()
            LuskoCleanerSetting(title: s.tellMe) {
                LuskoCleanerSwitch(on: rules.notify, label: s.tellMe) { on in whatsApp.change(rules: { $0.notify = on }) }
            }
            LuskoCleanerRule()
            LuskoCleanerLink(s.turnOff) { whatsApp.change(rules: { $0.on = false }) }.padding(.horizontal, 18).padding(.vertical, 18)
        }
        .cleanerCard()
    }

    private func kinds(_ picked: Set<WhatsAppDownloadCategory>, _ change: @escaping (Set<WhatsAppDownloadCategory>) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Text(verbatim: words.fileTypes).font(.system(size: 15, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
            LuskoCleanerChips(options: WhatsAppDownloadCategory.allCases, selection: picked, title: kind, change: change)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18).padding(.vertical, 14)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(words.fileTypes)
    }

    // MARK: Files that match already

    private var asking: some View {
        let s = text.s
        let files = whatsApp.matching
        return LuskoCleanerPage {
            title
        } top: {
            LuskoCleanerHeadline(words.firstTitle)
            LuskoCleanerPara(text.fill(s.waMatch, text.count(\.nFiles, files.count), text.size(sum(files))))
        } content: {
            LuskoCleanerScroll(spacing: 22) {
                LuskoCleanerThree {
                    choice(words.futureOnly, s.onlyFutureText, s.onlyFutureButton, .plain) { whatsApp.startDaily(includingExisting: false) }
                    choice(words.includeExisting, s.includeText, s.includeButton, .primary) { whatsApp.startDaily(includingExisting: true) }
                }
                LuskoCleanerLink(s.cancel) { whatsApp.back() }
            }
        }
    }

    private func choice(_ title: String, _ line: String, _ button: String, _ kind: LuskoCleanerButton.Kind,
                        _ action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: title).font(.system(size: 17, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
            Text(verbatim: line).font(.system(size: 14)).lineSpacing(2).foregroundStyle(LuskoTheme.ink2)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 4)
            Spacer(minLength: 16)
            LuskoCleanerButton(button, kind: kind, action: action)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .cleanerCard()
    }

    // MARK: Review and result

    private var review: some View {
        let s = text.s
        let files = whatsApp.reviewed
        let going = files.filter { $0.ticked && !$0.kept }
        return LuskoCleanerPage {
            LuskoCleanerBack(name: s.whatsApp) { whatsApp.back() }
        } top: {
            LuskoCleanerBigSize(bytes: sum(going)).padding(.top, 4)
            LuskoCleanerPara(text.fill(s.moveQuestion, text.count(\.nFiles, going.count)), lead: true)
        } content: {
            LuskoCleanerScroll {
                LuskoCleanerTwo {
                    LuskoCleanerRows(data: files) { file in
                        LuskoCleanerRow(title: file.name, detail: text.pair(kind(file.kind), text.date(file.date, "MMMd")),
                                        bytes: file.bytes, on: file.ticked, faded: !file.ticked,
                                        tick: { whatsApp.tick($0, file.id) }) {
                            LuskoCleanerExtension(name: file.name)
                        } extra: {
                            EmptyView()
                        }
                    }
                } side: {
                    LuskoCleanerNote(symbol: "arrow.uturn.backward", sentence: s.waUndo)
                    LuskoCleanerNote(symbol: "trash", sentence: text.old.spaceNote)
                }
            }
        } bar: {
            Text(verbatim: s.untickKeep).font(.system(size: 14)).foregroundStyle(LuskoTheme.ink2)
                .frame(maxWidth: .infinity, alignment: .leading)
            LuskoCleanerButton(s.back) { whatsApp.back() }.keyboardShortcut(.cancelAction)
            LuskoCleanerButton(text.old.confirmButton, kind: .primary) { whatsApp.move() }.disabled(going.isEmpty)
        }
    }

    private func result(_ moved: LuskoCleanerWhatsApp.Moved) -> some View {
        let s = text.s
        return LuskoCleanerPage {
            title
        } top: {
            EmptyView()
        } content: {
            LuskoCleanerScroll(spacing: 22) {
                LuskoCleanerDoneHead(bytes: moved.bytes,
                                     line: s.waMoved + (moved.failed > 0 ? " " + text.count(\.stayed, moved.failed) : ""),
                                     symbol: moved.failed > 0 ? "exclamationmark.triangle" : "checkmark",
                                     tone: moved.failed > 0 ? .warn : .ok)
                LuskoCleanerFlow(spacing: 10, lineSpacing: 10) {
                    LuskoCleanerButton(s.waBack) { whatsApp.back() }
                    LuskoCleanerButton(s.emptyToFree, symbol: "trash") { nav.go(.job(.trash), store: store) }
                }
                LuskoCleanerGain(freed: nil, trash: LuskoCleanerFacts.bytes(.trash, store.jobs) + moved.bytes)
            }
        }
    }

    // MARK: Filing

    private var filing: some View {
        let s = text.s
        let filing = whatsApp.filing
        return LuskoCleanerPage {
            title
        } top: {
            LuskoCleanerHeadline(s.fileTitle)
            LuskoCleanerPara(s.fileText)
        } tools: {
            tabs
        } content: {
            LuskoCleanerScroll {
                VStack(spacing: 0) {
                    LuskoCleanerSetting(title: s.fileAuto, detail: s.fileAutoText, tag: filingWords.experimental) {
                        LuskoCleanerSwitch(on: filing.on, label: s.fileAuto) { on in whatsApp.change(filing: { $0.on = on }) }
                    }
                    LuskoCleanerRule()
                    LuskoCleanerSetting(title: s.folder, detail: filing.folder) {
                        LuskoCleanerButton(s.choose, size: .small) { whatsApp.live?.chooseFolder() }
                            .accessibilityLabel("\(s.choose), \(s.folder)")
                    }
                    LuskoCleanerRule()
                    LuskoCleanerSetting(title: s.sortInto) {
                        LuskoCleanerPick(options: WhatsAppOrganizerLayout.allCases, selection: filing.layout, label: s.sortInto) {
                            switch $0 {
                            case .flat: return filingWords.flat
                            case .category: return filingWords.byType
                            case .month: return filingWords.byMonth
                            }
                        } pick: { pick in whatsApp.change(filing: { $0.layout = pick }) }
                    }
                    LuskoCleanerRule()
                    LuskoCleanerSetting(title: s.waitFirst) {
                        LuskoCleanerPick(options: WhatsAppDownloadSupport.allowedOrganizerDelayMinutes, selection: filing.delay,
                                         label: s.waitFirst) { text.minutes($0) } pick: { pick in
                            whatsApp.change(filing: { $0.delay = pick })
                        }
                    }
                    LuskoCleanerRule()
                    LuskoCleanerSetting(title: s.sameAgain) {
                        LuskoCleanerPick(options: WhatsAppDuplicateAction.allCases, selection: filing.repeated, label: s.sameAgain) {
                            switch $0 {
                            case .trashNew: return filingWords.trashDuplicate
                            case .keepBoth: return filingWords.keepBoth
                            case .replaceExisting: return filingWords.replaceExisting
                            }
                        } pick: { pick in whatsApp.change(filing: { $0.repeated = pick }) }
                    }
                    LuskoCleanerRule()
                    kinds(filing.kinds) { kinds in whatsApp.change(filing: { $0.kinds = kinds }) }
                }
                .cleanerCard()
                LuskoCleanerFine(s.fileNote).padding(.horizontal, 2)
            }
        } bar: {
            Text(verbatim: filing.last.map {
                text.fill(s.lastFiled, text.moment($0.date), text.number($0.moved), text.number($0.repeats))
            } ?? "")
                .font(.system(size: 14)).foregroundStyle(LuskoTheme.ink2).monospacedDigit()
                .frame(maxWidth: .infinity, alignment: .leading)
            if filing.busy { LuskoCleanerSpinner() }
            if filing.canUndo { LuskoCleanerButton(s.undoFiling) { whatsApp.live?.undoFiling() }.disabled(filing.busy) }
            LuskoCleanerButton(s.fileNow, kind: .primary) { whatsApp.live?.fileNow() }.disabled(filing.busy || !filing.on)
        }
    }
}
