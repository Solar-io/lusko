// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Network Analyzer: the user-visible strings. English only, ours (the LuskoStrings pattern: Lusko features keep their
// strings out of upstream's thirteen language files). TEST-LINKED.

import Foundation

enum LuskoNetStrings {
    static let activity = "Activity"
    static let connections = "Connections"
    static let title = "Network Analyzer"

    static let outgoing = "Outgoing"
    static let incoming = "Incoming"
    static let listening = "Listening"
    static let outbound = "Outbound"
    static let countries = "Countries"
    static let hubs = "Hubs"

    static let scopeAll = "All"
    static let scopeLocal = "Local"
    static let scopeExternal = "External"
    static let localNetwork = "Local network"
    static let unknown = "Unknown"

    static let filterPrompt = "Filter by name or PID"
    static let processesHeader = "Network Processes"
    static let noProcesses = "No network processes."
    static let overview = "Overview"
    static let topTalkers = "Top Talkers"
    static let recentDestinations = "Recent Destinations"
    static let recentDNS = "Recent DNS Lookups"
    static let counting = "Counting…"
    static let noDestinations = "No outside destinations yet."
    static let noLookups = "None yet."
    static let dnsNote = "Names Lusko looked up for these addresses. macOS does not let an app see other programs' DNS queries."

    static let columnProcess = "Process"
    static let columnRemote = "Remote address"
    static let columnCountry = "Country"
    static let columnNetwork = "Network"
    static let columnPort = "Port"
    static let columnProto = "Proto"
    static let columnDir = "Dir"
    static let columnState = "State"

    static let reading = "Reading the connections…"
    static let noMatch = "No connections match."
    static let unavailable = "The connection list is not available right now."
    static func showingFirst(_ shown: Int, of total: Int) -> String { "Showing the first \(shown) of \(total). Filter to narrow it." }

    static let unmappedHelp = "Show only the connections the map cannot place"
    static let mapCredit = "Places: IP Geolocation by DB-IP (CC BY 4.0) · Map: Natural Earth"
    static let closed = "Closed"
    static let last5Minutes = "Last 5 minutes"
    static let lastHour = "Last hour"
    static let last24Hours = "Last 24 hours"
    static let windowLabel = "How far back the map and table reach"
    static let historyNote = "Destinations from sockets that have closed stay for this long, in memory only. Brighter dots are open now."
    static func anycast(_ network: String) -> String { "\(network) (anycast)" }
    static func anycastNote(_ n: Int) -> String {
        "\(n) anycast connection\(n == 1 ? "" : "s") not placed: the address is shared by many cities"
    }
    static let origin = "Origin"
    static let originHelp = "Where this Mac is, from Location Services (city level)"
    static let yourMac = "Your Mac"
    static let homeTitle = "Show Your Mac on the Map"
    static let homeExplain = "Lusko can draw a line from your Mac to each place your connections go. To do that it asks Location Services once, at city level, for where your Mac is. Lusko does not save your location. To name your city for the Origin field, Apple's geocoding service receives your approximate coordinates."
    static let homeContinue = "Continue"
    static let homeNotNow = "Not Now"
    static let homeShow = "Show Your Mac…"
    static let homeOpenSettings = "Open Location Services…"
    static let homeDeclined = "Your Mac is not shown on the map."
    static let homeDenied = "Location Services is required to draw your Mac. Allow Lusko in System Settings › Privacy & Security › Location Services."
    static let homeOff = "Location Services is off. To draw your Mac, turn it on in System Settings › Privacy & Security › Location Services, then allow Lusko."
    static let homeUnavailable = "Your Mac's location is not available, so lines are not drawn."
    static let homeLocating = "Finding your Mac…"
    static let mapLabel = "Map of connection destinations"
    static let zoomIn = "Zoom in"
    static let zoomOut = "Zoom out"
    static let resetZoomHelp = "Double-click the map to show all of it"

    static func countTitle(_ id: String) -> String {
        switch id {
        case "connections": return "Every socket open on this Mac, listening ones included"
        case "outbound": return "Connections this Mac opened"
        case "listening": return "Sockets waiting for a connection"
        case "hubs": return "Different addresses outside this Mac's network"
        case "countries": return "Countries the map places connections in"
        default: return ""
        }
    }

    static func processHelp(_ name: String, pid: Int, connections: Int, listening: Int) -> String {
        "\(name) (PID \(pid)): \(connections) connection\(connections == 1 ? "" : "s"), \(listening) listening"
    }
}
