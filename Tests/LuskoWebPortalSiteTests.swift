// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WEB-PORTAL-REDESIGN: adding a site from its address, Remove with Undo, the §7.3 migration and the name/icon/id
// rules. Runs inside `LuskoWebPortalTests.runMainActorChecks`, against a scratch config file and a scratch defaults
// domain: nothing here touches the user's config or preferences, and nothing reaches the network (the checker is a
// stand-in).

import Foundation

extension LuskoWebPortalTests {
    @MainActor
    static func siteChecks(_ suite: TestSuite) async {
        recordMigration(suite)
        metadataRules(suite)
        allowedHostDefaults(suite)
        portalPlacementCleared(suite)
        await addAndRemove(suite)
        await rememberedPanel(suite)
    }

    // MARK: §7.3 the record migrates without losing anything

    @MainActor
    private static func recordMigration(_ suite: TestSuite) {
        func decode(_ json: String) -> LuskoWebAppRecord? {
            try? JSONDecoder().decode(LuskoWebAppRecord.self, from: Data(json.utf8))
        }
        let base = #""id":"web.thunk","displayName":"Thunk","environments":[{"id":"default","name":"Default","url":"https://thunk.example","dataStoreIdentifier":"6F9619FF-8B86-D011-B42D-00C04FC964FF"}]"#
        suite.expect(decode("{\(base),\"showInMenuBar\":true}")?.menuBar == .own, "showInMenuBar true becomes Own icon")
        suite.expect(decode("{\(base),\"showInMenuBar\":false}")?.menuBar == .off, "showInMenuBar false becomes Off")
        suite.expect(decode("{\(base)}")?.menuBar == .off, "neither key: Off, as before (no new icons appear)")
        suite.expect(decode("{\(base),\"showInMenuBar\":true,\"menuBar\":\"menu\"}")?.menuBar == .menu,
                     "the new key wins over the old one")
        guard let legacy = decode("{\(base),\"showInMenuBar\":true,\"keepWarm\":\"always\",\"zoom\":1.4}") else {
            suite.expect(false, "a legacy record decodes")
            return
        }
        suite.expect(legacy.environments.first?.dataStoreIdentifier?.uuidString
                        == "6F9619FF-8B86-D011-B42D-00C04FC964FF",
                     "the data store identifier is untouched, so nobody is signed out")
        suite.expect(legacy.keepWarm == .always && legacy.zoom == 1.4 && legacy.iconStyle == .logo,
                     "per-site options are kept; the icon defaults to the logo")
        guard let encoded = try? JSONEncoder().encode(legacy),
              let object = try? JSONSerialization.jsonObject(with: encoded) as? [String: Any] else {
            suite.expect(false, "the record encodes")
            return
        }
        suite.expect(object["menuBar"] as? String == "own" && object["showInMenuBar"] == nil,
                     "the writer emits menuBar and drops the old bool: got \(object.keys.sorted())")
        suite.expect(decode(String(decoding: encoded, as: UTF8.self)) == legacy, "and the file round-trips")
        suite.expect(legacy.instance.wantsStatusItem, "Own icon wants a status item")
        var menu = legacy
        menu.menuBar = .menu
        suite.expect(!menu.instance.wantsStatusItem, "In Lusko menu has no status item of its own")

        panelSizeAndPin(suite, decode: decode, base: base)
        panelMemory(suite, decode: decode, base: base)
    }

    // MARK: A pinned panel's position and whether it was open (follow-up to solar.io's 2026-12-21 request)

    @MainActor
    private static func panelMemory(_ suite: TestSuite, decode: (String) -> LuskoWebAppRecord?, base: String) {
        // A file from before the panel could be moved or reopened loads unchanged: no position, closed.
        guard let old = decode("{\(base),\"menuBar\":\"own\",\"panelSize\":\"large\",\"keepOnTop\":true}") else {
            suite.expect(false, "a record without panelTopLeft or panelOpen decodes")
            return
        }
        suite.expect(old.panelTopLeft == nil && !old.panelOpen && old.panelSize == .large && old.keepOnTop
                        && old.menuBar == .own,
                     "no panelTopLeft or panelOpen: no position, closed, the rest as written")
        guard let oldEncoded = try? JSONEncoder().encode(old),
              let oldObject = try? JSONSerialization.jsonObject(with: oldEncoded) as? [String: Any] else {
            suite.expect(false, "the old record encodes")
            return
        }
        suite.expect(oldObject["panelTopLeft"] == nil && oldObject["panelOpen"] as? Bool == false,
                     "an unmoved panel writes no position and panelOpen false")

        // A position and the open flag are written and come back.
        var moved = old
        moved.panelTopLeft = LuskoWebPanelPoint(x: 120.5, y: 800)
        moved.panelOpen = true
        guard let encoded = try? JSONEncoder().encode(moved),
              let object = try? JSONSerialization.jsonObject(with: encoded) as? [String: Any] else {
            suite.expect(false, "the moved record encodes")
            return
        }
        let point = object["panelTopLeft"] as? [String: Double]
        suite.expect(point?["x"] == 120.5 && point?["y"] == 800 && object["panelOpen"] as? Bool == true,
                     "the writer emits panelTopLeft {120.5, 800} and panelOpen true: got \(object)")
        suite.expect(decode(String(decoding: encoded, as: UTF8.self)) == moved, "and they round-trip")

        // Through the whole config document, the way config.json is read and written.
        guard var document = try? LuskoConfigDocument(serialized: Data("{\"schemaVersion\":1,\"webApps\":[{\(base)}]}".utf8)) else {
            suite.expect(false, "an old config.json with one site loads")
            return
        }
        suite.expect(document.webApps.first?.panelTopLeft == nil && document.webApps.first?.panelOpen == false,
                     "an old config.json loads with no position and the panel closed")
        document.webApps[0].panelTopLeft = LuskoWebPanelPoint(x: -300, y: 640)
        document.webApps[0].panelOpen = true
        guard let bytes = try? document.serialized(), let again = try? LuskoConfigDocument(serialized: bytes) else {
            suite.expect(false, "the edited config.json saves and reloads")
            return
        }
        suite.expect(again.webApps.first?.panelTopLeft == LuskoWebPanelPoint(x: -300, y: 640)
                        && again.webApps.first?.panelOpen == true,
                     "the position (even on a screen left of the main one) and the open flag survive a save and reload")
    }

    /// `rememberPanel` writes the file, leaves the rest of the record alone and does not rebuild sessions.
    @MainActor
    private static func rememberedPanel(_ suite: TestSuite) async {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("lusko-web-panel-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("config.json")
        let store = LuskoConfigStore(fileURL: file, autosaveDelay: 60)
        guard let scratch = UserDefaults(suiteName: "com.vorssaint.tests.lusko-web-panel.\(UUID().uuidString)") else {
            suite.expect(false, "a scratch defaults domain")
            return
        }
        let service = LuskoWebPortalService(store: store, defaults: scratch)
        let record = LuskoWebAppRecord(
            id: "web.pin", displayName: "Pin",
            environments: [LuskoWebEnvironment(id: "default", name: "Default", url: URL(string: "https://pin.example")!)],
            panelSize: .medium, keepOnTop: true)
        store.mutate { $0[webApp: "web.pin"] = record }
        store.saveNow()

        service.rememberPanel("web.pin", open: true)
        service.rememberPanel("web.pin", topLeft: CGPoint(x: 210, y: 700))
        var saved = service.records.first
        suite.expect(saved?.panelOpen == true && saved?.panelTopLeft == LuskoWebPanelPoint(x: 210, y: 700),
                     "the open flag and the dragged position are stored")
        suite.expect(saved?.keepOnTop == true && saved?.panelSize == .medium && saved?.displayName == "Pin",
                     "and nothing else on the record changes")
        let reloaded = (try? Data(contentsOf: file)).flatMap { try? LuskoConfigDocument(serialized: $0) }
        suite.expect(reloaded?.webApps.first?.panelOpen == true
                        && reloaded?.webApps.first?.panelTopLeft == LuskoWebPanelPoint(x: 210, y: 700),
                     "both are in config.json on disk")

        service.rememberPanel("web.pin", open: false)
        saved = service.records.first
        suite.expect(saved?.panelOpen == false && saved?.panelTopLeft == LuskoWebPanelPoint(x: 210, y: 700),
                     "closing clears the open flag and keeps the position")
        service.rememberPanel("web.nope", open: true)
        suite.expect(service.records.count == 1, "an unknown site is ignored")
    }

    // MARK: The panel's size and Keep on top (solar.io, 2026-12-21)

    @MainActor
    private static func panelSizeAndPin(_ suite: TestSuite, decode: (String) -> LuskoWebAppRecord?, base: String) {
        // A file from before sizes and pinning loads unchanged: Compact, not pinned, everything else as written.
        guard let old = decode("{\(base),\"menuBar\":\"own\",\"keepWarm\":\"never\",\"zoom\":1.2,\"iconStyle\":\"letter\"}") else {
            suite.expect(false, "a record without panelSize or keepOnTop decodes")
            return
        }
        suite.expect(old.panelSize == .compact && !old.keepOnTop,
                     "no panelSize or keepOnTop: Compact and not pinned (got \(old.panelSize), \(old.keepOnTop))")
        suite.expect(old.menuBar == .own && old.keepWarm == .never && old.zoom == 1.2 && old.iconStyle == .letter
                        && old.environments.first?.dataStoreIdentifier?.uuidString == "6F9619FF-8B86-D011-B42D-00C04FC964FF",
                     "and its other settings and its sign-in storage are untouched")

        // Both keys are read as written.
        let wide = decode("{\(base),\"panelSize\":\"wide\",\"keepOnTop\":true}")
        suite.expect(wide?.panelSize == .wide && wide?.keepOnTop == true, "panelSize and keepOnTop are read")
        for (raw, size) in [("compact", LuskoWebPanelSize.compact), ("medium", .medium), ("large", .large), ("wide", .wide)] {
            suite.expect(decode("{\(base),\"panelSize\":\"\(raw)\"}")?.panelSize == size, "\"\(raw)\" reads as \(size)")
        }

        // A changed size and pin are written and come back.
        var edited = old
        edited.panelSize = .large
        edited.keepOnTop = true
        guard let encoded = try? JSONEncoder().encode(edited),
              let object = try? JSONSerialization.jsonObject(with: encoded) as? [String: Any] else {
            suite.expect(false, "the edited record encodes")
            return
        }
        suite.expect(object["panelSize"] as? String == "large" && object["keepOnTop"] as? Bool == true,
                     "the writer emits panelSize \"large\" and keepOnTop true: got \(object["panelSize"] ?? "nil"), \(object["keepOnTop"] ?? "nil")")
        let back = decode(String(decoding: encoded, as: UTF8.self))
        suite.expect(back == edited && back?.panelSize == .large && back?.keepOnTop == true, "and they round-trip")

        // Through the whole config document, the way config.json is read and written.
        guard var document = try? LuskoConfigDocument(serialized: Data("{\"schemaVersion\":1,\"webApps\":[{\(base)}]}".utf8)) else {
            suite.expect(false, "an old config.json with one site loads")
            return
        }
        suite.expect(document.webApps.count == 1 && document.webApps[0].panelSize == .compact
                        && !document.webApps[0].keepOnTop,
                     "an old config.json loads with its site at Compact, not pinned")
        document.webApps[0].panelSize = .medium
        document.webApps[0].keepOnTop = true
        guard let bytes = try? document.serialized(), let again = try? LuskoConfigDocument(serialized: bytes) else {
            suite.expect(false, "the edited config.json saves and reloads")
            return
        }
        suite.expect(again.webApps.first?.panelSize == .medium && again.webApps.first?.keepOnTop == true,
                     "Medium and Keep on top survive a save and reload of config.json")
    }

    // MARK: §6.3 name, icon order and ids

    private static func metadataRules(_ suite: TestSuite) {
        typealias M = LuskoWebSiteMetadata
        let base = URL(string: "https://www.abc.com/news/")!
        let html = """
            <html><head>
            <meta property="og:site_name" content="ABC News &amp; More">
            <meta name='application-name' content='ABC App'>
            <link rel="icon" href="/favicon-16.png" sizes="16x16">
            <link rel="icon" href="/favicon-96.png" sizes="96x96">
            <link rel="mask-icon" href="/mask.svg">
            <link rel="icon" href="/logo.svg" type="image/svg+xml">
            <link rel="apple-touch-icon" href="https://cdn.abc.com/touch.png">
            <link rel="manifest" href="/site.webmanifest">
            </head></html>
            """
        let page = M.parsePage(html, baseURL: base)
        suite.expect(page.siteName == "ABC News & More" && page.applicationName == "ABC App",
                     "og:site_name and application-name are read, entities decoded")
        suite.expect(page.manifestURL?.absoluteString == "https://www.abc.com/site.webmanifest",
                     "the manifest link resolves against the page")
        suite.expect(page.icons.map(\.lastPathComponent) == ["favicon-96.png", "favicon-16.png"],
                     "icon links come largest first, SVG and mask icons skipped: got \(page.icons)")

        let manifestJSON = #"{"short_name":"ABC","name":"ABC News","icons":[{"src":"i/192.png","sizes":"192x192"},{"src":"i/1024.png","sizes":"1024x1024"},{"src":"i/mono.png","sizes":"512x512","purpose":"monochrome"}]}"#
        let manifest = M.parseManifest(Data(manifestJSON.utf8), baseURL: URL(string: "https://www.abc.com/site.webmanifest")!)
        suite.expect(manifest?.icons.map(\.lastPathComponent) == ["192.png", "1024.png"],
                     "manifest icons: up to 512 px preferred, monochrome skipped: got \(String(describing: manifest?.icons))")

        suite.expect(M.name(manifest: manifest, page: page, host: "www.abc.com") == "ABC", "short_name comes first")
        var noShort = manifest
        noShort?.shortName = nil
        suite.expect(M.name(manifest: noShort, page: page, host: "www.abc.com") == "ABC News", "then the manifest name")
        suite.expect(M.name(manifest: nil, page: page, host: "www.abc.com") == "ABC News & More", "then og:site_name")
        var appOnly = page
        appOnly.siteName = nil
        suite.expect(M.name(manifest: nil, page: appOnly, host: "www.abc.com") == "ABC App", "then application-name")
        suite.expect(M.name(manifest: nil, page: nil, host: "www.abc.com") == "ABC", "then the host: abc.com is ABC")
        suite.expect(M.hostName("www.wikipedia.org") == "Wikipedia", "a longer host label is capitalised")
        suite.expect(M.hostName("grafana.corp.example") == "Grafana", "a subdomain names an intranet site")

        let icons = M.iconCandidates(page: page, manifest: manifest, siteURL: base).map(\.absoluteString)
        suite.expect(icons == ["https://cdn.abc.com/touch.png", "https://www.abc.com/i/192.png",
                               "https://www.abc.com/i/1024.png", "https://www.abc.com/favicon-96.png",
                               "https://www.abc.com/favicon-16.png", "https://www.abc.com/favicon.ico"],
                     "icons: apple-touch, manifest, page links, /favicon.ico: got \(icons)")

        suite.expect(M.recordID(forHost: "www.abc.com", taken: []) == "web.abc", "the id is web.<site>")
        suite.expect(M.recordID(forHost: "abc.com", taken: ["web.abc", "web.abc-2"]) == "web.abc-3",
                     "a taken id gets the next free suffix")
        suite.expect(M.recordID(forHost: "192.168.1.4", taken: []) == "web.192-168-1-4", "an IP makes a usable id")

        // Security review: only http(s) is ever fetched, whatever the page links to; names are short plain text.
        let hostile = """
            <link rel="manifest" href="file:///etc/passwd">
            <link rel="apple-touch-icon" href="javascript:alert(1)">
            <link rel="icon" href="data:image/png;base64,AAAA" sizes="512x512">
            <link rel="icon" href="//cdn.example.net/ok.png">
            <meta property="og:site_name" content="  Line one\nLine\ttwo \(String(repeating: "x", count: 200)) ">
            """
        let bad = M.parsePage(hostile, baseURL: URL(string: "https://abc.com/")!)
        suite.expect(bad.manifestURL == nil && bad.appleTouchIcons.isEmpty,
                     "file: and javascript: links are dropped: got \(String(describing: bad.manifestURL)), \(bad.appleTouchIcons)")
        suite.expect(bad.icons.map(\.absoluteString) == ["https://cdn.example.net/ok.png"],
                     "a data: icon is dropped; a cross-origin https icon is kept: got \(bad.icons)")
        let candidates = M.iconCandidates(page: bad, manifest: nil, siteURL: URL(string: "https://abc.com/")!)
        suite.expect(candidates.allSatisfy(M.isFetchable) && candidates.count == 2,
                     "every icon candidate is http(s): got \(candidates)")
        suite.expect(!M.isFetchable(URL(string: "file:///etc/passwd")!) && !M.isFetchable(URL(string: "ftp://abc.com/x")!)
                        && M.isFetchable(URL(string: "http://abc.com")!),
                     "the scheme gate allows http and https only")
        let badManifest = M.parseManifest(
            Data(#"{"short_name":"A\u0000B\nC","icons":[{"src":"file:///x.png","sizes":"192x192"}]}"#.utf8),
            baseURL: URL(string: "https://abc.com/m.json")!)
        suite.expect(badManifest?.shortName == "A B C" && badManifest?.icons.isEmpty == true,
                     "manifest names lose control characters; file: icons are dropped: got \(String(describing: badManifest))")
        suite.expect(bad.siteName.map { $0.count <= M.maxNameLength && !$0.contains("\n") && $0.hasPrefix("Line one Line two x") } == true,
                     "a page's name is one short line: got \(String(describing: bad.siteName))")

        // Second security pass: links the page supplies never reach this Mac or the local network.
        for host in ["localhost", "printer.local", "app.localhost", "127.0.0.1", "10.1.2.3", "172.16.0.1",
                     "172.31.255.255", "192.168.1.1", "169.254.169.254", "100.64.0.1", "100.100.100.100",
                     "0.0.0.0", "2130706433", "127.1", "0x7f000001", "::1", "[::1]", "fd12:3456::1", "fc00::1", "fe80::1",
                     "::ffff:192.168.0.1"] {
            suite.expect(M.isLocalNetworkHost(host), "\(host) is local and refused")
        }
        for host in ["abc.com", "8.8.8.8", "172.32.0.1", "100.128.0.1", "192.169.0.1", "2606:4700::1111",
                     "localhost.example.com", "cafe.example.com", "123.example.com"] {
            suite.expect(!M.isLocalNetworkHost(host), "\(host) is public and allowed")
        }
        let sneaky = M.parsePage("""
            <link rel="manifest" href="http://192.168.1.1/manifest.json">
            <link rel="apple-touch-icon" href="http://[::1]:8080/a.png">
            <link rel="icon" href="http://router.local/i.png">
            <link rel="icon" href="https://cdn.example.net/ok.png">
            """, baseURL: URL(string: "https://abc.com/")!)
        suite.expect(sneaky.manifestURL == nil && sneaky.appleTouchIcons.isEmpty
                        && sneaky.icons.map(\.host) == ["cdn.example.net"],
                     "page links to local hosts are dropped: got \(String(describing: sneaky.manifestURL)), "
                        + "\(sneaky.appleTouchIcons), \(sneaky.icons)")
        let intranet = M.iconCandidates(page: nil, manifest: nil, siteURL: URL(string: "http://10.0.0.5/")!)
        suite.expect(intranet.map(\.absoluteString) == ["http://10.0.0.5/favicon.ico"],
                     "the typed address itself may be local: its /favicon.ico is still tried")
        let pub = URL(string: "https://abc.com/")!
        suite.expect(M.checkBase(typed: pub, final: URL(string: "http://192.168.1.1/login")) == pub,
                     "a public site redirecting onto the local network keeps the typed address as its base")
        suite.expect(M.checkBase(typed: pub, final: URL(string: "https://www.abc.com/home")!)
                        .absoluteString == "https://www.abc.com/home", "a public redirect is followed")
        let lan = URL(string: "http://10.0.0.5/")!
        suite.expect(M.checkBase(typed: lan, final: URL(string: "http://10.0.0.5/app")!).absoluteString
                        == "http://10.0.0.5/app", "a typed local address may redirect within the local network")

        // Each redirect hop is judged before it is requested, not only where the chain ended.
        func followed(_ from: String, _ to: String) -> Bool {
            let session = URLSession(configuration: .ephemeral)
            defer { session.invalidateAndCancel() }
            let hop = HTTPURLResponse(url: URL(string: from)!, statusCode: 302, httpVersion: nil, headerFields: nil)!
            final class Box: @unchecked Sendable { var request: URLRequest? }
            let box = Box()
            // Stands in for DNS: two names point inside the network, every other name is somewhere public.
            let guardian = LuskoWebRedirectGuard { $0 == "nowhere.example" ? [] : ["inside.example", "nas.example"].contains($0) ? ["203.0.113.7", "192.168.1.9"] : ["203.0.113.7"] }
            guardian.urlSession(session, task: session.dataTask(with: hop.url!), willPerformHTTPRedirection: hop,
                                               newRequest: URLRequest(url: URL(string: to)!)) { box.request = $0 }
            return box.request != nil
        }
        suite.expect(!followed("https://abc.com/", "http://192.168.1.1/login"), "a public site cannot redirect the fetch onto the local network")
        suite.expect(followed("https://abc.com/", "https://www.abc.com/home"), "a public redirect is followed")
        suite.expect(followed("http://10.0.0.5/", "http://10.0.0.5/app"), "a local address may redirect within the local network")

        suite.expect(!followed("https://abc.com/", "https://inside.example/"), "a public name that resolves onto the local network is refused")
        suite.expect(!followed("https://abc.com/", "https://nowhere.example/"), "a public site cannot redirect to a name that resolves to nothing")
        suite.expect(followed("http://nas.example/", "https://nas.example/"), "a name on the local network may redirect within it")
        suite.expect(M.resolvedAddresses("localhost").contains { $0 == "127.0.0.1" || $0 == "::1" }, "the system resolver gives numbers")

        func kept(on page: String) -> [String] {
            let url = URL(string: page)!
            let dns: (String) -> [String] = { ["inside.example", "nas.example"].contains($0) ? ["192.168.1.9"] : ["203.0.113.7"] }
            let linked = M.parsePage(#"<link rel="icon" href="https://inside.example/i.png">"#, baseURL: url)
            return M.iconsToFetch(page: linked, manifest: nil, siteURL: url, resolve: dns).map(\.lastPathComponent)
        }
        suite.expect(kept(on: "https://abc.com/") == ["favicon.ico"], "a public page's link to a name that resolves locally is dropped: \(kept(on: "https://abc.com/"))")
        suite.expect(kept(on: "https://nas.example/") == ["i.png", "favicon.ico"], "a page on the local network keeps it: \(kept(on: "https://nas.example/"))")

        // A page may name any number of hosts; only the few that are fetched are looked up.
        var lookups = 0
        let many = (0..<400).map { #"<link rel="icon" href="https://h\#($0).example/i.png">"# }.joined()
        let crowded = M.parsePage(many, baseURL: URL(string: "https://abc.com/")!)
        let tried = M.iconsToFetch(page: crowded, manifest: nil, siteURL: URL(string: "https://abc.com/")!) { _ in
            lookups += 1
            return ["203.0.113.7"]
        }
        suite.expect(tried.count == 5 && lookups <= 10, "400 links, \(tried.count) tried, \(lookups) lookups")

        var plain = LuskoWebAppRecord(id: "web.abc", displayName: "ABC",
                                      environments: [LuskoWebEnvironment(id: "default", name: "Default",
                                                                         url: URL(string: "https://abc.com")!)])
        suite.expect(M.configOnlyOptions(plain).isEmpty, "a site added from the page has no config-only options")
        plain.environments[0].allowedHosts = ["abc.com"]
        suite.expect(M.configOnlyOptions(plain).isEmpty, "the exact host older builds wrote still counts as default")
        plain.environments.append(LuskoWebEnvironment(id: "home", name: "Home", url: URL(string: "https://home.abc.com")!))
        plain.userAgent = .safari
        suite.expect(M.configOnlyOptions(plain) == ["2 addresses (Default, Home)", "browser identity"],
                     "two addresses and a user agent are named: got \(M.configOnlyOptions(plain))")
    }

    // MARK: §7.2 default allowed hosts

    private static func allowedHostDefaults(_ suite: TestSuite) {
        func hosts(_ text: String) -> [String] {
            LuskoWebURLInput.defaultAllowedHosts(for: URL(string: text)!)
        }
        suite.expect(hosts("https://www.abc.com/x") == ["*.abc.com"], "a site allows its domain and every subdomain")
        suite.expect(hosts("https://news.bbc.co.uk") == ["*.bbc.co.uk"], "a two-part suffix keeps the domain")
        suite.expect(hosts("http://localhost:3000") == ["localhost"], "localhost stays exact")
        suite.expect(hosts("http://10.0.0.5") == ["10.0.0.5"], "an IP stays exact")
        suite.expect(hosts("http://intranet/") == ["intranet"], "a single-label host stays exact")
        // Security review: a shared hosting suffix never becomes a wildcard; the exact host is allowed instead.
        for (address, exact) in [("https://you.github.io/app", "you.github.io"),
                                 ("https://bucket.s3.amazonaws.com", "bucket.s3.amazonaws.com"),
                                 ("https://abc123.ngrok-free.app", "abc123.ngrok-free.app"),
                                 ("https://home.duckdns.org", "home.duckdns.org"),
                                 ("https://x.trycloudflare.com", "x.trycloudflare.com"),
                                 ("https://shop.wixsite.com/me", "shop.wixsite.com"),
                                 ("https://pub-1.r2.dev", "pub-1.r2.dev"),
                                 ("https://github.io", "github.io")] {
            suite.expect(hosts(address) == [exact], "\(address) allows only \(exact): got \(hosts(address))")
        }
        suite.expect(!LuskoWebLinkPolicy.isHostAllowed("someone-else.github.io", in: hosts("https://you.github.io")),
                     "another github.io site is not allowed in the panel")
        suite.expect(LuskoWebURLInput.registrableDomain("you.github.io") == nil
                        && LuskoWebURLInput.registrableDomain("docs.github.com") == "github.com",
                     "github.io is shared, github.com is not")
        suite.expect(LuskoWebSiteMetadata.recordID(forHost: "you.github.io", taken: []) == "web.you",
                     "a site on a shared suffix still gets a readable id")
        suite.expect(LuskoWebLinkPolicy.isHostAllowed("news.abc.com", in: hosts("https://abc.com"))
                        && LuskoWebLinkPolicy.isHostAllowed("abc.com", in: hosts("https://abc.com"))
                        && !LuskoWebLinkPolicy.isHostAllowed("evilabc.com", in: hosts("https://abc.com")),
                     "the wildcard covers the bare domain and subdomains, not look-alikes")
    }

    // MARK: §7.3 Web Portal's own globe goes

    private static func portalPlacementCleared(_ suite: TestSuite) {
        guard let scratch = UserDefaults(suiteName: "com.vorssaint.tests.lusko-web-placement.\(UUID().uuidString)") else {
            suite.expect(false, "a scratch defaults domain")
            return
        }
        let portalEntry = LuskoMenuBarTools.entry(forToolID: "webPortal")
        let other = LuskoMenuBarTools.entry(forToolID: "downloader")
        scratch.set([other, portalEntry, "/Applications/Notes.app"], forKey: DefaultsKey.luskoMenuBarApps)
        scratch.set(["downloader", "webPortal"], forKey: LuskoNavDefaults.menuItems)
        suite.expect(LuskoWebPortalFeature.clearPortalPlacement(in: scratch), "a stored placement is cleared")
        suite.expect(scratch.stringArray(forKey: DefaultsKey.luskoMenuBarApps) == [other, "/Applications/Notes.app"],
                     "Web Portal's own icon goes; other icons stay")
        suite.expect(scratch.stringArray(forKey: LuskoNavDefaults.menuItems) == ["downloader"],
                     "its Lusko-menu row goes; other rows stay")
        suite.expect(!LuskoWebPortalFeature.clearPortalPlacement(in: scratch), "a second run changes nothing")
    }

    // MARK: §6.3 add, §6.5 remove and Undo

    @MainActor
    private static func addAndRemove(_ suite: TestSuite) async {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("lusko-web-site-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("config.json")
        let store = LuskoConfigStore(fileURL: file, autosaveDelay: 60)
        guard let scratch = UserDefaults(suiteName: "com.vorssaint.tests.lusko-web-site.\(UUID().uuidString)") else {
            suite.expect(false, "a scratch defaults domain")
            return
        }
        let service = LuskoWebPortalService(store: store, defaults: scratch)
        var checked: [URL] = []
        let logo = Data([0x89, 0x50, 0x4E, 0x47])
        let answers: (URL) async -> LuskoWebSiteCheckResult? = { url in
            checked.append(url)
            return url.host() == "abc.com" ? LuskoWebSiteCheckResult(name: "ABC", iconData: logo) : nil
        }

        suite.expect(await service.addSite(address: "mailto:x@abc.com", check: answers) == .notWeb,
                     "a non-web address is refused")
        suite.expect(await service.addSite(address: "abc.con", check: answers) == .unreachable(host: "abc.con"),
                     "an address that does not answer is reported")
        suite.expect(service.records.isEmpty, "nothing is written before the check succeeds")

        let added = await service.addSite(address: "abc.com", check: answers)
        suite.expect(added == .added(id: "web.abc", name: "ABC"), "abc.com is added as ABC: got \(added)")
        suite.expect(checked.map(\.absoluteString) == ["https://abc.con", "https://abc.com"],
                     "the typed address is checked as https: got \(checked)")
        guard let abc = service.records.first else {
            suite.expect(false, "the record exists")
            return
        }
        suite.expect(abc.menuBar == .own && abc.instance.wantsStatusItem,
                     "a new site gets exactly its own menu bar icon")
        suite.expect(abc.environments.first?.dataStoreIdentifier != nil,
                     "a new site has its own persistent sign-in storage at once")
        suite.expect(abc.environments.first?.allowedHosts == ["*.abc.com"], "its default allowed hosts are its domain")
        suite.expect(LuskoWebChromeCache(defaults: scratch, recordID: "web.abc").icon == logo,
                     "its logo is cached for the icon and the row")
        let onDisk = (try? Data(contentsOf: file)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        suite.expect(onDisk.contains("\"web.abc\"") && onDisk.contains("\"menuBar\""), "the site is saved to the file")

        let named = await service.addSite(address: "abc.com", name: "  Work ABC ", check: answers)
        suite.expect(named == .added(id: "web.abc-2", name: "Work ABC"),
                     "a typed name wins, and a second ABC gets its own id: got \(named)")
        let anyway = await service.addSite(address: "grafana.corp.example", anyway: true, check: answers)
        suite.expect(anyway == .added(id: "web.grafana", name: "Grafana"),
                     "Add anyway skips the check and names the site from its host: got \(anyway)")
        suite.expect(service.orderedSessions.map(\.record.id) == ["web.abc", "web.abc-2", "web.grafana"],
                     "each site has a session, in order")

        let identifier = service.records[1].environments.first?.dataStoreIdentifier
        guard let removal = service.removeSite("web.abc-2") else {
            suite.expect(false, "remove returns what it removed")
            return
        }
        suite.expect(removal.index == 1 && service.records.map(\.id) == ["web.abc", "web.grafana"],
                     "remove takes the record out")
        suite.expect(service.session(for: "web.abc-2") == nil, "and its session (so its panel and icon go)")
        suite.expect(service.recordsKeptBySweep.contains { $0.id == "web.abc-2" },
                     "the storage sweep keeps a site removed this session")
        service.restore(removal)
        suite.expect(service.records.map(\.id) == ["web.abc", "web.abc-2", "web.grafana"],
                     "Undo puts it back in the same place")
        suite.expect(service.records[1].environments.first?.dataStoreIdentifier == identifier && identifier != nil,
                     "with the same storage, so it is still signed in")
        service.restore(removal)
        suite.expect(service.records.count == 3, "a second Undo does not duplicate it")
        await service.orderedSessions.asyncForEach { await $0.stop() }
    }
}

private extension Array {
    func asyncForEach(_ body: (Element) async -> Void) async {
        for element in self { await body(element) }
    }
}
