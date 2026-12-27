// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleaner's window, the lists of the four newer jobs. Installers are plain files. A project's folders stand under the
// project, each with the command that makes it again. Docker images are split by whether they can be pulled again. Browser
// data stands under its browser, which has to be closed first.

import AppKit
import Combine
import SwiftUI

enum LuskoCleanerJobScreens {
    /// `docker` is false on a Mac without the docker tool, which then has no Docker screen at all.
    @MainActor
    static func guest(_ job: LuskoCleanerJob, _ text: LuskoCleanerText, docker: Bool = true) -> LuskoCleanerGuest? {
        guard job != .docker || docker, let words = LuskoCleanerJobWords.newer(job, text) else { return nil }
        var guest = LuskoCleanerGuest(words: words, list: { AnyView(LuskoCleanerBrowsersScreen(words: words)) })
        switch job {
        case .installers: guest.list = { AnyView(LuskoCleanerInstallersScreen(words: words)) }
        case .projects: guest.list = { AnyView(LuskoCleanerProjectsScreen(words: words)) }
        case .docker: guest.list = { AnyView(LuskoCleanerDockerScreen(words: words)) }
        default: guest.note = { AnyView(LuskoCleanerOpenBrowsers(items: $0)) }
        }
        return guest
    }
}

/// The size of what is listed, and "Tick all" for the whole list.
private struct LuskoCleanerTickAll: View {
    let job: LuskoCleanerJob
    let items: [LuskoCleanerItem]
    var title: String?
    var size = LuskoCleanerButton.Size.regular
    @EnvironmentObject private var store: LuskoCleanerStore
    @Environment(\.cleanerText) private var text

    var body: some View {
        let all = items.allSatisfy(\.ticked)
        LuskoCleanerButton(all ? text.s.untickAll : title ?? text.s.tickAll, size: size) {
            store.setTicked(!all, ids: Set(items.map(\.id)), in: job)
        }
        .disabled(items.isEmpty)
    }
}

// MARK: - Installers

private struct LuskoCleanerInstallersScreen: View {
    let words: LuskoCleanerJobWords
    @EnvironmentObject private var store: LuskoCleanerStore
    @Environment(\.cleanerText) private var text

    var body: some View {
        let items = (store.jobs[.installers]?.items ?? []).sorted { $0.bytes > $1.bytes }
        let going = items.filter(\.ticked)
        LuskoCleanerPage {
            LuskoCleanerTitle(words, text.s)
        } top: {
            LuskoCleanerTotal(bytes: LuskoCleanerFacts.sum(items), line: text.fill(text.newer.installersHeader, words.count(items.count)))
        } tools: {
            LuskoCleanerTickAll(job: .installers, items: items)
        } content: {
            LuskoCleanerScroll {
                LuskoCleanerRows(data: items) { row($0) }
                LuskoCleanerListNotes(job: .installers)
            }
        } bar: {
            LuskoCleanerPickBar(.installers, count: going.isEmpty ? nil : words.count(going.count), bytes: LuskoCleanerFacts.sum(going))
        }
    }

    private func row(_ item: LuskoCleanerItem) -> some View {
        let age = item.date.map { text.fill(text.s.untouched, text.shortAge(days: LuskoCleanerFacts.days(since: $0))) } ?? ""
        return LuskoCleanerRow(title: item.title, detail: LuskoCleanerFinder.folder(item), bytes: item.bytes, on: item.ticked,
                               canTick: item.canTick, marks: item.marks, path: item.path, spoken: age,
                               tick: { store.setTicked($0, ids: [item.id], in: .installers) }) {
            LuskoCleanerExtension(name: item.title)
        } extra: {
            LuskoCleanerAge(age: age)
        }
    }
}

/// How long something has been left alone, beside its size.
private struct LuskoCleanerAge: View {
    let age: String

    var body: some View {
        Text(verbatim: age).font(.system(size: 13)).foregroundStyle(LuskoTheme.ink2).monospacedDigit().lineLimit(1).fixedSize()
            .accessibilityHidden(true)
    }
}

// MARK: - Project folders

private struct LuskoCleanerProjectsScreen: View {
    let words: LuskoCleanerJobWords
    @EnvironmentObject private var store: LuskoCleanerStore
    @Environment(\.cleanerText) private var text

    var body: some View {
        let items = store.jobs[.projects]?.items ?? []
        let projects = LuskoCleanerProject.all(items)
        let quiet = LuskoCleanerProject.quiet(items)
        let going = items.filter(\.ticked)
        LuskoCleanerPage {
            LuskoCleanerTitle(words, text.s)
        } top: {
            LuskoCleanerTotal(bytes: LuskoCleanerFacts.sum(items),
                              line: text.fill(text.newer.projectsHeader, text.count(text.newer.nProjects, projects.count)))
        } content: {
            LuskoCleanerScroll(spacing: 14) {
                // One click for the usual answer; a project somebody is working on takes its own.
                if !quiet.isEmpty {
                    LuskoCleanerTickAll(job: .projects, items: quiet, title: quiet.count == items.count ? nil : text.newer.tickQuiet,
                                        size: .small)
                }
                ForEach(projects) { LuskoCleanerProjectCard(project: $0) }
                LuskoCleanerListNotes(job: .projects)
            }
        } bar: {
            LuskoCleanerPickBar(.projects, count: going.isEmpty ? nil : words.count(going.count), bytes: LuskoCleanerFacts.sum(going))
        }
    }
}

private struct LuskoCleanerProjectCard: View {
    let project: LuskoCleanerProject
    @EnvironmentObject private var store: LuskoCleanerStore
    @Environment(\.cleanerText) private var text

    var body: some View {
        let on = project.going == project.items.count
        let age = project.date.map { text.fill(text.s.untouched, text.shortAge(days: LuskoCleanerFacts.days(since: $0))) } ?? ""
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 13) {
                LuskoCleanerCheckbox(on: on, mixed: project.going > 0 && !on,
                                     label: [project.name, text.size(project.bytes), age].filter { !$0.isEmpty }.joined(separator: ", ")) {
                    toggle($0)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: project.name).font(.system(size: 16, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
                    Text(verbatim: LuskoCleanerFinder.short(project.id)).font(.system(size: 12.5)).foregroundStyle(LuskoTheme.muted)
                        .truncationMode(.middle)
                }
                .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).accessibilityHidden(true)
                if project.isRecent { LuskoCleanerMarks(marks: [.recentlyUsed]) } else { LuskoCleanerAge(age: age) }
                LuskoCleanerRound(symbol: "folder", label: text.s.showInFinder) { LuskoCleanerFinder.show(project.id) }
                Text(verbatim: text.size(project.bytes)).font(.system(size: 20, weight: .medium)).foregroundStyle(LuskoTheme.ink)
                    .frame(minWidth: 74, alignment: .trailing).fixedSize().accessibilityHidden(true)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .contentShape(Rectangle())
            .onTapGesture { toggle(!on) }
            ForEach(project.items) { item in
                LuskoCleanerRule()
                folder(item)
            }
        }
        .monospacedDigit()
        .cleanerCard()
        .cleanerSelected(on)
    }

    /// One folder, with what makes it again. A project's only folder is ticked at the top of the card.
    private func folder(_ item: LuskoCleanerItem) -> some View {
        let name = LuskoCleanerProject.folder(item)
        let command = LuskoCleanerProject.command(for: name) { FileManager.default.fileExists(atPath: project.id + "/" + $0) }
        let back = command.map { text.fill(text.newer.comesBack, $0) } ?? text.newer.comesBackBuild
        let alone = project.items.count == 1
        return HStack(spacing: 13) {
            if alone {
                Color.clear.frame(width: 22, height: 22)
            } else {
                LuskoCleanerCheckbox(on: item.ticked, label: "\(name), \(text.size(item.bytes)), \(LuskoCleanerText.plain(back))") {
                    store.setTicked($0, ids: [item.id], in: .projects)
                }
            }
            Text(verbatim: name).font(.system(size: 14, weight: .medium)).foregroundStyle(LuskoTheme.ink)
                .lineLimit(1).truncationMode(.middle).frame(minWidth: 118, alignment: .leading).accessibilityHidden(!alone)
            LuskoCleanerSentence(back, weight: .medium, boldInk: LuskoTheme.ink2).font(.system(size: 13)).foregroundStyle(LuskoTheme.muted)
                .lineLimit(1).truncationMode(.tail).frame(maxWidth: .infinity, alignment: .leading).accessibilityHidden(!alone)
            Text(verbatim: text.size(item.bytes)).font(.system(size: 14)).foregroundStyle(LuskoTheme.ink2).fixedSize()
                .opacity(alone ? 0 : 1).accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 42)
        .contentShape(Rectangle())
        .onTapGesture { store.setTicked(!item.ticked, ids: [item.id], in: .projects) }
        .help(item.path.map(LuskoCleanerFinder.short) ?? name)
    }

    private func toggle(_ on: Bool) { store.setTicked(on, ids: Set(project.items.map(\.id)), in: .projects) }
}

// MARK: - Docker images

private struct LuskoCleanerDockerScreen: View {
    let words: LuskoCleanerJobWords
    @EnvironmentObject private var store: LuskoCleanerStore
    @Environment(\.cleanerText) private var text

    var body: some View {
        let s = text.newer
        let items = (store.jobs[.docker]?.items ?? []).sorted { $0.bytes > $1.bytes }
        let going = items.filter(\.ticked)
        LuskoCleanerPage {
            LuskoCleanerTitle(words, text.s)
        } top: {
            LuskoCleanerTotal(bytes: LuskoCleanerFacts.sum(items), line: text.fill(s.dockerHeader, words.count(items.count)))
        } content: {
            LuskoCleanerScroll(spacing: 22) {
                group(s.dockerPulled, items.filter { !$0.marks.contains(.builtHere) })
                group(s.dockerBuilt, items.filter { $0.marks.contains(.builtHere) })
                VStack(alignment: .leading, spacing: 6) {
                    LuskoCleanerFine(s.dockerSizes).padding(.horizontal, 2)
                    LuskoCleanerListNotes(job: .docker)
                }
            }
        } bar: {
            LuskoCleanerPickBar(.docker, count: going.isEmpty ? nil : words.count(going.count), bytes: LuskoCleanerFacts.sum(going))
        }
    }

    @ViewBuilder
    private func group(_ title: String, _ items: [LuskoCleanerItem]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 9) {
                LuskoCleanerSection(title: title, detail: text.size(LuskoCleanerFacts.sum(items))) {
                    LuskoCleanerTickAll(job: .docker, items: items, size: .small)
                }
                LuskoCleanerRows(data: items) { row($0) }
            }
        }
    }

    private func row(_ item: LuskoCleanerItem) -> some View {
        let image = LuskoCleanerImageName(item.title)
        let age = item.date.map { text.fill(text.s.ageOld, text.longAge(days: LuskoCleanerFacts.days(since: $0))) } ?? ""
        return LuskoCleanerRow(title: image.name, detail: image.number, bytes: item.bytes, on: item.ticked, canTick: item.canTick,
                               spoken: age, tick: { store.setTicked($0, ids: [item.id], in: .docker) }) {
            EmptyView()
        } extra: {
            LuskoCleanerAge(age: age)
        }
    }
}

// MARK: - Browser data

private struct LuskoCleanerBrowsersScreen: View {
    let words: LuskoCleanerJobWords
    @EnvironmentObject private var store: LuskoCleanerStore
    @EnvironmentObject private var nav: LuskoCleanerNav
    @EnvironmentObject private var settings: LuskoCleanerSettings
    @Environment(\.cleanerText) private var text
    @Environment(\.cleanerNarrow) private var narrow

    var body: some View {
        let items = store.jobs[.browsers]?.items ?? []
        let browsers = LuskoCleanerBrowserData.browsers(items)
        let going = items.filter(\.ticked)
        LuskoCleanerPage {
            LuskoCleanerTitle(words, text.s)
        } top: {
            LuskoCleanerHeadline(text.newer.browsersHeader)
            LuskoCleanerPara(text.newer.browsersKeep)
        } content: {
            LuskoCleanerScroll(spacing: 14) {
                LuskoCleanerTiles(browsers, across: narrow ? 1 : 2, spacing: 14) { LuskoCleanerBrowserCard(browser: $0) }
                if !settings.access.fullDisk, !browsers.contains(where: { $0.id == "com.apple.Safari" }) {
                    LuskoCleanerNote(symbol: "lock", sentence: text.newer.safariLocked) {
                        LuskoCleanerButton(text.s.allowAccess, size: .small) { settings.ask(.fullDisk) }
                    }
                }
                LuskoCleanerListNotes(job: .browsers)
            }
        } bar: {
            LuskoCleanerPickBar(.browsers, count: going.isEmpty ? nil : words.count(going.count), bytes: LuskoCleanerFacts.sum(going))
        }
        // Closing or opening a browser changes what can go, so the list is read again.
        .onReceive(LuskoCleanerBrowserApps.changes) { bundle in
            guard browsers.contains(where: { $0.id == bundle }) else { return }
            nav.scan([.browsers], store: store)
        }
    }
}

private struct LuskoCleanerBrowserCard: View {
    let browser: LuskoCleanerBrowserData
    @EnvironmentObject private var store: LuskoCleanerStore
    @Environment(\.cleanerText) private var text

    var body: some View {
        let bytes = LuskoCleanerFacts.sum(browser.items)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 13) {
                LuskoCleanerAppIcon(bundle: browser.id).frame(width: 40, height: 40)
                Text(verbatim: browser.name).font(.system(size: 17, weight: .semibold)).foregroundStyle(LuskoTheme.ink).lineLimit(1)
                    .cleanerHeading().frame(maxWidth: .infinity, alignment: .leading)
                if bytes > 0 {
                    Text(verbatim: text.size(bytes)).font(.system(size: 17, weight: .medium)).foregroundStyle(LuskoTheme.ink).fixedSize()
                }
            }
            .padding(.bottom, 11)
            if browser.isOpen {
                LuskoCleanerOpenBrowser(bundle: browser.id, name: browser.name).padding(.bottom, 11)
            }
            ForEach(browser.profiles) { profile in
                if browser.profiles.count > 1 {
                    LuskoCleanerRule()
                    Text(verbatim: profile.id).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(LuskoTheme.muted)
                        .lineLimit(1).truncationMode(.middle).padding(.top, 9).padding(.bottom, 2).cleanerHeading()
                }
                ForEach(profile.items) { item in
                    if browser.profiles.count == 1 || item.id != profile.items.first?.id { LuskoCleanerRule() }
                    row(item, profile: browser.profiles.count > 1 ? profile.id : "")
                }
            }
        }
        .monospacedDigit()
        .padding(.horizontal, 16).padding(.top, 15).padding(.bottom, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .cleanerCard()
    }

    private func row(_ item: LuskoCleanerItem, profile: String) -> some View {
        let label = LuskoCleanerBrowserData.label(item)
        // An open browser is said once, at the top of its card.
        let size = [browser.isOpen ? "" : item.detail, item.bytes > 0 ? text.size(item.bytes) : ""].filter { !$0.isEmpty }.joined(separator: ", ")
        return HStack(spacing: 12) {
            LuskoCleanerCheckbox(on: item.ticked, label: [browser.name, profile, label, size].filter { !$0.isEmpty }.joined(separator: ", ")) {
                store.setTicked($0, ids: [item.id], in: .browsers)
            }
            .disabled(!item.canTick)
            Text(verbatim: label).font(.system(size: 14, weight: .medium)).foregroundStyle(item.canTick ? LuskoTheme.ink : LuskoTheme.muted)
                .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: size).font(.system(size: 13.5)).foregroundStyle(LuskoTheme.ink2).lineLimit(1).fixedSize()
        }
        .frame(minHeight: 42)
        .contentShape(Rectangle())
        .onTapGesture { if item.canTick { store.setTicked(!item.ticked, ids: [item.id], in: .browsers) } }
        .accessibilityElement(children: .contain)
    }
}

/// A browser that has to be closed first, with the button that asks it to.
private struct LuskoCleanerOpenBrowser: View {
    let bundle: String
    let name: String
    @Environment(\.cleanerText) private var text

    var body: some View {
        LuskoCleanerNote(symbol: "exclamationmark.triangle", sentence: text.fill(text.newer.browserOpen, name), tone: .warn) {
            LuskoCleanerButton(text.fill(text.newer.quit, name), size: .small) { LuskoCleanerBrowserApps.quit(bundle) }
        }
    }
}

/// In the review: the browsers opened since the list was made. Their rows would only be left behind.
private struct LuskoCleanerOpenBrowsers: View {
    let items: [LuskoCleanerItem]
    @State private var turn = 0

    var body: some View {
        let open = LuskoCleanerBrowserData.browsers(items).filter { LuskoCleanerBrowserApps.isOpen($0.id) }
        VStack(spacing: 14) { ForEach(open) { LuskoCleanerOpenBrowser(bundle: $0.id, name: $0.name) } }
            .id(turn)
            .onReceive(LuskoCleanerBrowserApps.changes) { _ in turn += 1 }
    }
}

@MainActor
private enum LuskoCleanerBrowserApps {
    static func isOpen(_ bundle: String) -> Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: bundle).isEmpty }

    /// Asks, as Cmd-Q does: the browser may still say no.
    static func quit(_ bundle: String) {
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundle) { app.terminate() }
    }

    /// The bundle identifier of an app that just opened or closed.
    static let changes: AnyPublisher<String, Never> = {
        let center = NSWorkspace.shared.notificationCenter
        return center.publisher(for: NSWorkspace.didLaunchApplicationNotification)
            .merge(with: center.publisher(for: NSWorkspace.didTerminateApplicationNotification))
            .compactMap { ($0.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier }
            // A browser lets go of its files a moment after it is gone.
            .delay(for: .seconds(0.6), scheduler: DispatchQueue.main).eraseToAnyPublisher()
    }()
}

/// The app's own icon, or a globe where the app is gone and only its data is left.
private struct LuskoCleanerAppIcon: View {
    let bundle: String

    var body: some View {
        if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable().interpolation(.high).accessibilityHidden(true)
        } else {
            LuskoCleanerIcon(name: "globe", size: 22).foregroundStyle(LuskoTheme.muted).frame(width: 40, height: 40)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(LuskoTheme.well))
        }
    }
}
