// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The running JotCalc: one web view while its window is open and none otherwise, so nothing is asked of the network
// with the window closed. Serves the bundled files, enforces the live-rates rule, keeps the backup copy of the sheets
// and puts a restored one back (LuskoJotCalcBackup), and answers the page's dialogs, file pickers, exports and links.
// APP-ONLY.

import AppKit
import WebKit

/// Serves `Contents/Resources/JotCalc` at `lusko-jotcalc://app/`.
final class LuskoJotCalcSchemeHandler: NSObject, WKURLSchemeHandler {
    private let root: URL

    init(root: URL) { self.root = root }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url else { return task.didFailWithError(URLError(.badURL)) }
        if url == LuskoJotCalcWeb.bootURL {
            return answer(task, url: url, status: 200, type: "text/html; charset=utf-8", data: LuskoJotCalcWeb.bootPage)
        }
        guard let file = LuskoJotCalcWeb.file(for: url, root: root), let data = try? Data(contentsOf: file) else {
            return answer(task, url: url, status: 404, type: "text/plain", data: Data())
        }
        answer(task, url: url, status: 200, type: LuskoJotCalcWeb.mimeType(forExtension: file.pathExtension), data: data)
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}

    private func answer(_ task: WKURLSchemeTask, url: URL, status: Int, type: String, data: Data) {
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                             headerFields: ["Content-Type": type, "Cache-Control": "no-store"])
        else { return task.didFailWithError(URLError(.badServerResponse)) }
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }
}

@MainActor
final class LuskoJotCalcSession: NSObject {
    static let shared = LuskoJotCalcSession()

    static var bundledRoot: URL? { Bundle.main.resourceURL?.appendingPathComponent("JotCalc", isDirectory: true) }

    private var webView: WKWebView?
    private weak var holder: NSView?
    /// True once the page holds everything the backup copy holds; only then may the page overwrite that copy.
    private var mirrorArmed = false
    private var liveRates = true
    private var observers: [NSObjectProtocol] = []

    private var words: LuskoJotCalcStrings { .current }
    private var container: URL { LuskoConfigPaths.containerURL }

    private override init() {
        super.init()
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.flushBeforeQuit() }
            },
            center.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.applyRatesSetting() }
            },
            center.addObserver(forName: LuskoJotCalcBackup.didQueueRestore, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.restart() }
            },
        ]
    }

    // MARK: The window

    /// Puts the web view in `holder`, starting JotCalc if it is not running.
    func show(in holder: NSView) {
        self.holder = holder
        let view = webView ?? makeWebView()
        webView = view
        view.frame = holder.bounds
        view.autoresizingMask = [.width, .height]
        holder.addSubview(view)
        DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
    }

    /// The window is going: take the last words down, then let the web view go.
    func windowClosed() {
        holder = nil
        guard let view = webView else { return }
        view.removeFromSuperview()
        flush(view) { [weak self] in
            // Shown again in the meantime: the same view is back in a window.
            guard let self, self.holder == nil, self.webView === view else { return }
            self.discard()
        }
    }

    private func discard() {
        webView?.stopLoading()
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: LuskoJotCalcWeb.messageName)
        webView?.navigationDelegate = nil
        webView?.uiDelegate = nil
        webView = nil
        mirrorArmed = false
    }

    private func makeWebView() -> WKWebView {
        let configuration = WKWebViewConfiguration()
        if let root = Self.bundledRoot {
            configuration.setURLSchemeHandler(LuskoJotCalcSchemeHandler(root: root), forURLScheme: LuskoJotCalcWeb.scheme)
        }
        configuration.websiteDataStore = WKWebsiteDataStore(forIdentifier: LuskoJotCalcWeb.dataStoreID)
        let content = configuration.userContentController
        content.add(LuskoJotCalcMessages(self), name: LuskoJotCalcWeb.messageName)
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = self
        view.uiDelegate = self
        view.setAccessibilityIdentifier("app.jotCalc.web")
        liveRates = LuskoJotCalcDefaults.liveRates()
        addScripts(to: content, liveRates: liveRates)
        // Nothing loads until the network rule is in place.
        installRules(in: view, liveRates: liveRates) { [weak view] in
            view?.load(URLRequest(url: LuskoJotCalcWeb.bootURL))
        }
        return view
    }

    // MARK: Network

    /// Replaces the view's network rule. When it cannot be compiled, nothing more is loaded.
    private func installRules(in view: WKWebView, liveRates: Bool, then next: @escaping @MainActor () -> Void) {
        WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: LuskoJotCalcWeb.ruleListID(liveRates: liveRates),
            encodedContentRuleList: LuskoJotCalcWeb.contentRules(liveRates: liveRates)) { [weak self, weak view] list, _ in
            MainActor.assumeIsolated {
                guard let self, let view else { return }
                // A later switch wins over an earlier compile that finished late.
                guard liveRates == self.liveRates else { return }
                guard let list else { return self.fail() }
                view.configuration.userContentController.removeAllContentRuleLists()
                view.configuration.userContentController.add(list)
                next()
            }
        }
    }

    private func applyRatesSetting() {
        let wanted = LuskoJotCalcDefaults.liveRates()
        guard wanted != liveRates, let view = webView else { return }
        liveRates = wanted
        addScripts(to: view.configuration.userContentController, liveRates: wanted)
        view.evaluateJavaScript(LuskoJotCalcWeb.liveRatesScript(wanted), completionHandler: nil)
        installRules(in: view, liveRates: wanted) { [weak self, weak view] in
            // Switched on, JotCalc starts again so it asks for rates now instead of within the hour. Switched while the
            // window was still opening, nothing has loaded yet: this rule replaced the one the first load waited for.
            if wanted || view?.url == nil { self?.restart() }
        }
    }

    /// The scripts every page load starts with: replaced, not added to, when the rates switch moves.
    private func addScripts(to content: WKUserContentController, liveRates: Bool) {
        content.removeAllUserScripts()
        for source in [LuskoJotCalcWeb.liveRatesScript(liveRates), LuskoJotCalcWeb.documentStartScript] {
            content.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
    }

    private func fail() {
        discard()
        let alert = NSAlert()
        alert.messageText = words.cannotOpen
        alert.addButton(withTitle: words.ok)
        alert.runModal()
        LuskoAppWindow.existing(LuskoJotCalcFeature.descriptor.id)?.closeIfOpen()
    }

    // MARK: Sheets

    /// Saves what is on screen, then runs the start-up again (restore first, then JotCalc).
    private func restart() {
        guard let view = webView else { return }
        flush(view) { [weak self, weak view] in
            guard let self, let view, self.webView === view else { return }
            self.mirrorArmed = false
            view.load(URLRequest(url: LuskoJotCalcWeb.bootURL))
        }
    }

    private func flush(_ view: WKWebView, then done: @escaping @MainActor () -> Void) {
        guard mirrorArmed else { return done() }
        view.callAsyncJavaScript(LuskoJotCalcWeb.flushScript, arguments: [:], in: nil, in: .page) { [weak self] result in
            MainActor.assumeIsolated {
                if let self, self.mirrorArmed, case .success(let value) = result, let json = value as? String {
                    LuskoJotCalcBackup.writeMirror(rows: json, container: self.container)
                }
                done()
            }
        }
    }

    /// Quit waits, two seconds at most, for the page's last save and its copy.
    private func flushBeforeQuit() {
        guard let view = webView, mirrorArmed else { return }
        var done = false
        flush(view) { done = true }
        let deadline = Date().addingTimeInterval(2)
        while !done, Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
    }

    /// Before JotCalc runs: hand its database whatever a restore owes it.
    private func restoreThenLoad(_ view: WKWebView) {
        Task { @MainActor in
            var restored = false
            do {
                let json = try await view.callAsyncJavaScript(LuskoJotCalcWeb.readForRestoreScript,
                                                              contentWorld: .page) as? String
                if let json, let database = LuskoJotCalcBackup.decodeRows(json) {
                    let plan = LuskoJotCalcBackup.restorePlan(
                        database: database,
                        mirror: LuskoJotCalcBackup.read(LuskoJotCalcBackup.mirrorPath, container: container),
                        pending: LuskoJotCalcBackup.read(LuskoJotCalcBackup.pendingPath, container: container))
                    if !plan.isEmpty, let rows = LuskoJotCalcBackup.encodeRows(plan) {
                        _ = try await view.callAsyncJavaScript(LuskoJotCalcWeb.writeRestoredScript,
                                                               arguments: ["json": rows], contentWorld: .page)
                    }
                    LuskoJotCalcBackup.clearPending(container: container)
                    restored = true
                }
            } catch {
                // JotCalc still opens. The backup copy and any waiting restore stay as they are for next time.
                NSLog("Lusko: JotCalc's sheets could not be restored: %@", error.localizedDescription)
            }
            guard self.webView === view else { return }
            self.mirrorArmed = false
            view.load(URLRequest(url: LuskoJotCalcWeb.appURL))
            self.armOnLoad = restored
        }
    }

    private var armOnLoad = false

    fileprivate func received(_ message: WKScriptMessage) {
        guard mirrorArmed, message.frameInfo.isMainFrame, let json = message.body as? String else { return }
        LuskoJotCalcBackup.writeMirror(rows: json, container: container)
    }
}

/// The content controller holds its handler strongly; this keeps it from holding the session's web view alive.
private final class LuskoJotCalcMessages: NSObject, WKScriptMessageHandler {
    private weak var session: LuskoJotCalcSession?
    init(_ session: LuskoJotCalcSession) { self.session = session }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        MainActor.assumeIsolated { session?.received(message) }
    }
}

// MARK: - Navigation and exports

extension LuskoJotCalcSession: WKNavigationDelegate, WKDownloadDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { return decisionHandler(.cancel) }
        if action.shouldPerformDownload {
            return decisionHandler(["blob", "data"].contains(url.scheme?.lowercased() ?? "") ? .download : .cancel)
        }
        switch LuskoJotCalcWeb.navigation(to: url, clicked: action.navigationType == .linkActivated) {
        case .allow:
            decisionHandler(action.targetFrame == nil ? .cancel : .allow)
        case .openExternally:
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
        case .cancel:
            decisionHandler(.cancel)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if webView.url == LuskoJotCalcWeb.bootURL { return restoreThenLoad(webView) }
        guard webView.url == LuskoJotCalcWeb.appURL, armOnLoad else { return }
        armOnLoad = false
        mirrorArmed = true
        // The first copy, once JotCalc has made its first sheet.
        flush(webView) {}
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        mirrorArmed = false
        webView.load(URLRequest(url: LuskoJotCalcWeb.bootURL))
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String,
                  completionHandler: @escaping (URL?) -> Void) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = suggestedFilename
        panel.canCreateDirectories = true
        panel.prompt = words.save
        panel.beginOnKeyWindow { response in
            guard response == .OK, let url = panel.url else { return completionHandler(nil) }
            // The panel already asked before replacing; a download refuses an existing file.
            try? FileManager.default.removeItem(at: url)
            completionHandler(url)
        }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        if (error as NSError).code == NSURLErrorCancelled { return }
        let alert = NSAlert()
        alert.messageText = words.saveFailed
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: words.ok)
        alert.runModal()
    }
}

// MARK: - Dialogs and file pickers

extension LuskoJotCalcSession: WKUIDelegate {
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        present(message, buttons: [words.ok], in: webView) { _ in completionHandler() }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        present(message, buttons: [words.ok, words.cancel], in: webView) { completionHandler($0 == .alertFirstButtonReturn) }
    }

    private func present(_ message: String, buttons: [String], in view: WKWebView,
                         answer: @escaping (NSApplication.ModalResponse) -> Void) {
        let alert = NSAlert()
        alert.messageText = message
        for button in buttons { alert.addButton(withTitle: button) }
        if let window = view.window, window.attachedSheet == nil {
            alert.beginSheetModal(for: window, completionHandler: answer)
        } else {
            answer(alert.runModal())
        }
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = false
        panel.prompt = words.choose
        panel.beginOnKeyWindow { completionHandler($0 == .OK ? panel.urls : nil) }
    }
}
