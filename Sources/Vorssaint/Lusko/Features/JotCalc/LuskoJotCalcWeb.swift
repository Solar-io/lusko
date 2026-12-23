// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The rules around JotCalc's web view that need no web view: which file a request may read, which hosts the page may
// reach, which navigations stay inside, and the scripts Lusko runs in the page. TEST-LINKED.

import Foundation

enum LuskoJotCalcWeb {
    static let scheme = "lusko-jotcalc"
    static let host = "app"
    static let appURL = URL(string: "lusko-jotcalc://app/index.html")!
    /// A blank page of the same origin, served from memory: restored sheets are written here, before JotCalc runs.
    static let bootURL = URL(string: "lusko-jotcalc://app/lusko-boot.html")!
    static let bootPage = Data("<!doctype html><meta charset=\"utf-8\"><title>JotCalc</title>".utf8)
    /// JotCalc's own storage, apart from every other web view in Lusko.
    static let dataStoreID = UUID(uuidString: "7C2D9A41-5B0E-4E8C-9F3A-1D6B2C4E8A90")!
    static let sourceURL = URL(string: "https://github.com/Solar-io/lusko/tree/main/Vendor/jotcalc")!

    /// The bundled file a request names, or nil. Only this origin, only regular files that really are inside `root`
    /// once links are resolved, and no `..`, however it is spelled.
    static func file(for url: URL, root: URL, fileManager: FileManager = .default) -> URL? {
        guard url.scheme?.lowercased() == scheme, url.host?.lowercased() == host,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        var parts: [String] = []
        for raw in components.percentEncodedPath.split(separator: "/", omittingEmptySubsequences: true) {
            guard let part = String(raw).removingPercentEncoding, part != "..", part != ".",
                  !part.contains("/"), !part.contains("\\"), !part.contains("\0") else { return nil }
            parts.append(part)
        }
        if parts.isEmpty { parts = ["index.html"] }
        let base = root.standardizedFileURL.resolvingSymlinksInPath()
        let file = parts.reduce(base) { $0.appendingPathComponent($1) }.resolvingSymlinksInPath()
        guard file.path.hasPrefix(base.path + "/") else { return nil }
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: file.path, isDirectory: &isDirectory), !isDirectory.boolValue else { return nil }
        return file
    }

    static func mimeType(forExtension pathExtension: String) -> String {
        switch pathExtension.lowercased() {
        case "html": return "text/html; charset=utf-8"
        case "js": return "text/javascript; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "json": return "application/json"
        case "txt": return "text/plain; charset=utf-8"
        case "png": return "image/png"
        case "ico": return "image/x-icon"
        case "svg": return "image/svg+xml"
        case "woff": return "font/woff"
        case "woff2": return "font/woff2"
        default: return "application/octet-stream"
        }
    }

    // MARK: Network

    /// The only two services JotCalc may reach, and only with live rates on.
    static let rateHosts = ["api.frankfurter.dev", "api.coingecko.com"]

    /// The WKContentRuleList source: everything is blocked, then the page's own files and in-memory URLs are let
    /// through, plus the two rate services when `liveRates` is on.
    static func contentRules(liveRates: Bool) -> String {
        var allowed = ["^\(scheme)://\(host)/", "^blob:", "^data:"]
        if liveRates {
            allowed += rateHosts.map { "^https://\($0.replacingOccurrences(of: ".", with: "\\."))/" }
        }
        var rules: [[String: Any]] = [["trigger": ["url-filter": ".*"], "action": ["type": "block"]]]
        rules += allowed.map { ["trigger": ["url-filter": $0], "action": ["type": "ignore-previous-rules"]] }
        let data = (try? JSONSerialization.data(withJSONObject: rules, options: [.sortedKeys])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    static func ruleListID(liveRates: Bool) -> String { "lusko.jotcalc.rates-\(liveRates ? "on" : "off")" }

    // MARK: Navigation

    enum Navigation: Equatable {
        /// Stays in the window.
        case allow
        /// A link someone clicked, to a web page or an address: the default browser or mail app takes it.
        case openExternally
        /// Refused.
        case cancel
    }

    static func navigation(to url: URL, clicked: Bool) -> Navigation {
        if url.scheme?.lowercased() == scheme { return url.host?.lowercased() == host ? .allow : .cancel }
        guard clicked, ["https", "http", "mailto"].contains(url.scheme?.lowercased() ?? "") else { return .cancel }
        return .openExternally
    }

    // MARK: Scripts

    static let messageName = "luskoJotCalc"

    /// Tells JotCalc whether live rates are on, so it says so instead of reporting a failure. Set before its code runs
    /// and again when the switch moves (Vendor/jotcalc/lusko.patch reads it). The network rule is what enforces it.
    static func liveRatesScript(_ liveRates: Bool) -> String {
        "window.__luskoLiveRates = \(liveRates); window.dispatchEvent(new Event('lusko:live-rates'))"
    }

    /// Added before any of JotCalc's code runs. After every change to the sheets it hands the whole table to Lusko
    /// (for the backup copy), and it keeps an export's `blob:` URL alive long enough for WebKit to download it.
    /// It only listens: a failure here never touches the save itself.
    static let documentStartScript = """
    (() => {
      const NAME = 'jotcalc-db'
      const revoke = URL.revokeObjectURL.bind(URL)
      URL.revokeObjectURL = (url) => { setTimeout(() => revoke(url), 60000) }
      const request = (r) => new Promise((resolve, reject) => { r.onsuccess = () => resolve(r.result); r.onerror = () => reject(r.error) })
      const readAll = async () => {
        if (!(await indexedDB.databases()).some((d) => d.name === NAME)) return null
        const db = await request(indexedDB.open(NAME))
        try {
          if (!db.objectStoreNames.contains('sheets')) return null
          return JSON.stringify(await request(db.transaction('sheets').objectStore('sheets').getAll()))
        } finally { db.close() }
      }
      let timer
      const send = async () => {
        try {
          const sheets = await readAll()
          if (sheets !== null) window.webkit.messageHandlers.\(messageName).postMessage(sheets)
        } catch (error) { console.warn('Lusko could not copy the sheets', error) }
      }
      const transaction = IDBDatabase.prototype.transaction
      IDBDatabase.prototype.transaction = function (...args) {
        const tx = transaction.apply(this, args)
        try {
          const stores = typeof args[0] === 'string' ? [args[0]] : Array.from(args[0])
          if (this.name === NAME && args[1] === 'readwrite' && stores.includes('sheets')) {
            tx.addEventListener('complete', () => { clearTimeout(timer); timer = setTimeout(send, 800) })
          }
        } catch (error) { console.warn(error) }
        return tx
      }
      window.__luskoJotCalcSheets = readAll
    })()
    """

    /// The sheets after JotCalc's own autosave (400 ms after the last key) has had time to run.
    static let flushScript = """
    await new Promise((resolve) => setTimeout(resolve, 500))
    return await window.__luskoJotCalcSheets()
    """

    /// On the boot page: opens JotCalc's database, creating it as JotCalc 1.5.8 lays it out (Dexie version 5) when this
    /// Mac has none, and returns every sheet in it.
    static let readForRestoreScript = """
    const request = (r) => new Promise((resolve, reject) => { r.onsuccess = () => resolve(r.result); r.onerror = () => reject(r.error) })
    const exists = (await indexedDB.databases()).some((d) => d.name === 'jotcalc-db')
    const opening = exists ? indexedDB.open('jotcalc-db') : indexedDB.open('jotcalc-db', 50)
    opening.onupgradeneeded = () => {
      const db = opening.result
      const sheets = db.createObjectStore('sheets', { keyPath: 'id' })
      for (const name of ['updatedAt', 'name', 'favorite', 'folder']) sheets.createIndex(name, name)
      db.createObjectStore('rates', { keyPath: 'key' }).createIndex('updatedAt', 'updatedAt')
    }
    const db = await request(opening)
    try { return JSON.stringify(await request(db.transaction('sheets').objectStore('sheets').getAll())) } finally { db.close() }
    """

    /// Writes the sheets in the `json` argument, all or none.
    static let writeRestoredScript = """
    const request = (r) => new Promise((resolve, reject) => { r.onsuccess = () => resolve(r.result); r.onerror = () => reject(r.error) })
    const db = await request(indexedDB.open('jotcalc-db'))
    try {
      const tx = db.transaction('sheets', 'readwrite')
      for (const sheet of JSON.parse(json)) tx.objectStore('sheets').put(sheet)
      await new Promise((resolve, reject) => { tx.oncomplete = resolve; tx.onerror = tx.onabort = () => reject(tx.error) })
    } finally { db.close() }
    return true
    """
}
