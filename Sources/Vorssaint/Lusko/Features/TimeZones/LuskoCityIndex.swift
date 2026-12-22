// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The city index: which places Lusko knows, what people call them, and which time zone each one keeps. Used by Time
// Zones (search, the converter) and by the Command Bar's "time in <city>", so both answer to the same names.
//
// TEST-LINKED, Foundation only. No network and no bundled database: the places come from the time zone list macOS
// carries (`TimeZone.knownTimeZoneIdentifiers`), named by the last part of the identifier. Three small tables cover
// what that list gets wrong or leaves out: renamed cities (Kiev is Kyiv), large cities that share another city's zone
// (San Francisco keeps Los Angeles's), and everyday names (NYC, Saigon).

import Foundation

/// A place and the time zone it keeps. Two places may share a zone, so the name is part of the identity.
struct LuskoCity: Hashable, Identifiable, Sendable {
    let name: String
    let zoneID: String

    var id: String { stored }
    var timeZone: TimeZone { TimeZone(identifier: zoneID) ?? .gmt }

    /// How a pinned city is kept in the preferences: "America/Los_Angeles|San Francisco".
    var stored: String { zoneID + "|" + name }

    init(name: String, zoneID: String) {
        self.name = name
        self.zoneID = zoneID
    }

    /// Nil for a zone this Mac does not know, so a damaged entry is skipped instead of shown as GMT.
    init?(stored: String) {
        let parts = stored.split(separator: "|", maxSplits: 1).map(String.init)
        guard let zone = parts.first, TimeZone(identifier: zone) != nil else { return nil }
        zoneID = zone
        name = parts.count == 2 && !parts[1].isEmpty ? parts[1] : LuskoCityIndex.city(forZone: zone).name
    }

    /// The few letters that stand for the city in the menu bar: "NY", "SF", "LON".
    var code: String {
        let words = name.split(whereSeparator: { $0 == " " || $0 == "-" })
        if words.count > 1 { return String(words.prefix(3).compactMap(\.first)).uppercased() }
        return String(name.prefix(3)).uppercased()
    }
}

enum LuskoCityIndex {
    struct Entry {
        let city: LuskoCity
        let foldedName: String
        /// Other names, found the same way as the name itself: "bombay", "saigon", "nyc".
        let aliases: [String]
        /// Short codes that only count when typed whole, so "es" does not offer New York for "est".
        let codes: [String]
        /// Large cities come first among equal matches.
        let isMajor: Bool
        /// The city the zone is named after: for a country name, Tokyo is a better answer than Fukuoka.
        let namesZone: Bool
        /// The country in English, folded, so "japan" finds Tokyo.
        let country: String?
    }

    // MARK: Lookups

    /// Up to `limit` cities for what was typed: exact name first, then names that start with it, then a later word that
    /// does, then anything containing it, then cities in a country with that name.
    static func search(_ query: String, limit: Int = 8) -> [LuskoCity] {
        let wanted = fold(query)
        guard !wanted.isEmpty else { return [] }
        return entries
            .compactMap { entry in rank(entry, wanted).map { (entry: entry, rank: $0) } }
            .sorted { a, b in
                if a.rank != b.rank { return a.rank < b.rank }
                if a.entry.isMajor != b.entry.isMajor { return a.entry.isMajor }
                if a.rank == countryRank, a.entry.namesZone != b.entry.namesZone { return a.entry.namesZone }
                return a.entry.foldedName < b.entry.foldedName
            }
            .prefix(limit)
            .map(\.entry.city)
    }

    /// The city with exactly this name, everyday name or (unless switched off) short code.
    static func match(_ name: String, includingCodes: Bool = true) -> LuskoCity? {
        let wanted = fold(name)
        guard !wanted.isEmpty else { return nil }
        if let city = byName[wanted] { return city }
        return includingCodes ? byCode[wanted] : nil
    }

    /// The city that names a zone, for the Mac's own clock. Old spellings map to the current one.
    static func city(forZone zoneID: String) -> LuskoCity {
        if let city = byZone[zoneID] { return city }
        if let renamed = renamed[zoneID], let city = byZone[renamed.zoneID] { return city }
        let last = zoneID.split(separator: "/").last.map(String.init) ?? zoneID
        return LuskoCity(name: display(last), zoneID: zoneID)
    }

    /// The country a city is in, in the person's language. Nil when macOS does not say.
    static func country(of city: LuskoCity, locale: Locale = .current) -> String? {
        countryCodes[city.zoneID].flatMap { locale.localizedString(forRegionCode: $0) }
    }

    /// Lower case, no accents, and spaces for the punctuation people leave out ("St. John's", "Port-au-Prince").
    static func fold(_ text: String) -> String {
        let plain = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .lowercased()
        var out = ""
        for character in plain {
            switch character {
            case ".", "'", "\u{2019}": continue
            case "_", "-", ",", "/": out.append(" ")
            default: out.append(character)
            }
        }
        return out.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func rank(_ entry: Entry, _ wanted: String) -> Int? {
        let names = [entry.foldedName] + entry.aliases
        if names.contains(wanted) || entry.codes.contains(wanted) { return 0 }
        if names.contains(where: { $0.hasPrefix(wanted) }) { return 1 }
        if names.contains(where: { $0.contains(" " + wanted) }) { return 2 }
        // One letter in the middle of a word is noise, not a match.
        if wanted.count > 1, names.contains(where: { $0.contains(wanted) }) { return 3 }
        if wanted.count > 2, entry.country?.hasPrefix(wanted) == true { return countryRank }
        return nil
    }

    private static let countryRank = 4

    // MARK: The index, built once

    static let entries: [Entry] = {
        var built: [Entry] = []
        var seen: Set<String> = []
        let english = Locale(identifier: "en_US")
        func add(_ name: String, _ zoneID: String, isMajor: Bool, namesZone: Bool = true) {
            let folded = fold(name)
            guard TimeZone(identifier: zoneID) != nil, seen.insert(folded).inserted else { return }
            built.append(Entry(city: LuskoCity(name: name, zoneID: zoneID), foldedName: folded,
                               aliases: aliases[name] ?? [], codes: codes[name] ?? [], isMajor: isMajor,
                               namesZone: namesZone,
                               country: countryCodes[zoneID].flatMap { english.localizedString(forRegionCode: $0) }
                                   .map(fold)))
        }
        for (name, zoneID) in sharedZoneCities { add(name, zoneID, isMajor: true, namesZone: false) }
        for identifier in TimeZone.knownTimeZoneIdentifiers {
            // "GMT" and the like are not places; UTC is in the table above.
            guard identifier.contains("/") else { continue }
            if let current = renamed[identifier] {
                // The old spelling stays findable as an alias. A macOS that only knows the old identifier keeps using it.
                let zoneID = TimeZone(identifier: current.zoneID) == nil ? identifier : current.zoneID
                add(current.name, zoneID, isMajor: major.contains(current.name))
                continue
            }
            let name = display(identifier.split(separator: "/").last.map(String.init) ?? identifier)
            add(name, identifier, isMajor: major.contains(name))
        }
        return built
    }()

    private static let byName: [String: LuskoCity] = {
        var map: [String: LuskoCity] = [:]
        for entry in entries where map[entry.foldedName] == nil { map[entry.foldedName] = entry.city }
        for entry in entries {
            for alias in entry.aliases where map[alias] == nil { map[alias] = entry.city }
        }
        return map
    }()

    private static let byCode: [String: LuskoCity] = {
        var map: [String: LuskoCity] = [:]
        for entry in entries {
            for code in entry.codes where map[code] == nil { map[code] = entry.city }
        }
        return map
    }()

    /// The city that gave each zone its name, not a city that shares it.
    private static let byZone: [String: LuskoCity] = {
        var map: [String: LuskoCity] = [:]
        for entry in entries {
            let last = entry.city.zoneID.split(separator: "/").last.map { fold(String($0)) }
            if map[entry.city.zoneID] == nil || last == entry.foldedName { map[entry.city.zoneID] = entry.city }
        }
        map["GMT"] = map["UTC"]
        return map
    }()

    /// Zone to country code, from the table that ships with macOS beside the zones themselves.
    private static let countryCodes: [String: String] = {
        guard let table = try? String(contentsOfFile: "/usr/share/zoneinfo/zone.tab", encoding: .utf8) else { return [:] }
        var map: [String: String] = [:]
        for line in table.split(separator: "\n") where !line.hasPrefix("#") {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            if fields.count >= 3 { map[String(fields[2])] = String(fields[0]) }
        }
        return map
    }()

    private static func display(_ part: String) -> String {
        properNames[part] ?? part.replacingOccurrences(of: "_", with: " ")
    }

    // MARK: Tables

    private static let properNames: [String: String] = [
        "St_Johns": "St. John's", "DumontDUrville": "Dumont d'Urville", "Sao_Paulo": "São Paulo",
        "Bogota": "Bogotá", "Zurich": "Zürich", "Reunion": "Réunion", "Curacao": "Curaçao", "Asuncion": "Asunción",
        "St_Helena": "St. Helena", "St_Kitts": "St. Kitts", "St_Lucia": "St. Lucia", "St_Thomas": "St. Thomas",
        "St_Vincent": "St. Vincent", "St_Barthelemy": "St. Barthélemy", "Sao_Tome": "São Tomé",
    ]

    /// Places whose identifier changed spelling. macOS lists some under the old one, some under both.
    private static let renamed: [String: LuskoCity] = [
        "Asia/Calcutta": LuskoCity(name: "Kolkata", zoneID: "Asia/Kolkata"),
        "Asia/Katmandu": LuskoCity(name: "Kathmandu", zoneID: "Asia/Kathmandu"),
        "Asia/Rangoon": LuskoCity(name: "Yangon", zoneID: "Asia/Yangon"),
        "Asia/Saigon": LuskoCity(name: "Ho Chi Minh City", zoneID: "Asia/Ho_Chi_Minh"),
        "Asia/Ho_Chi_Minh": LuskoCity(name: "Ho Chi Minh City", zoneID: "Asia/Ho_Chi_Minh"),
        "Europe/Kiev": LuskoCity(name: "Kyiv", zoneID: "Europe/Kyiv"),
        "Europe/Uzhgorod": LuskoCity(name: "Uzhhorod", zoneID: "Europe/Uzhgorod"),
        "Europe/Zaporozhye": LuskoCity(name: "Zaporizhzhia", zoneID: "Europe/Zaporozhye"),
        "America/Godthab": LuskoCity(name: "Nuuk", zoneID: "America/Nuuk"),
        "America/Indianapolis": LuskoCity(name: "Indianapolis", zoneID: "America/Indiana/Indianapolis"),
        "America/Buenos_Aires": LuskoCity(name: "Buenos Aires", zoneID: "America/Argentina/Buenos_Aires"),
        "America/Louisville": LuskoCity(name: "Louisville", zoneID: "America/Kentucky/Louisville"),
        "Pacific/Truk": LuskoCity(name: "Chuuk", zoneID: "Pacific/Chuuk"),
        "Pacific/Ponape": LuskoCity(name: "Pohnpei", zoneID: "Pacific/Pohnpei"),
        "Pacific/Enderbury": LuskoCity(name: "Kanton", zoneID: "Pacific/Kanton"),
        "Atlantic/Faeroe": LuskoCity(name: "Faroe", zoneID: "Atlantic/Faroe"),
    ]

    /// Large cities without a zone of their own.
    private static let sharedZoneCities: [(String, String)] = [
        ("UTC", "UTC"),
        ("San Francisco", "America/Los_Angeles"), ("San Diego", "America/Los_Angeles"),
        ("San Jose", "America/Los_Angeles"), ("Seattle", "America/Los_Angeles"),
        ("Portland", "America/Los_Angeles"), ("Las Vegas", "America/Los_Angeles"),
        ("Salt Lake City", "America/Denver"), ("Albuquerque", "America/Denver"),
        ("Austin", "America/Chicago"), ("Dallas", "America/Chicago"), ("Houston", "America/Chicago"),
        ("San Antonio", "America/Chicago"), ("Minneapolis", "America/Chicago"), ("New Orleans", "America/Chicago"),
        ("Nashville", "America/Chicago"), ("St. Louis", "America/Chicago"), ("Kansas City", "America/Chicago"),
        ("Milwaukee", "America/Chicago"), ("Memphis", "America/Chicago"),
        ("Boston", "America/New_York"), ("Washington", "America/New_York"), ("Philadelphia", "America/New_York"),
        ("Atlanta", "America/New_York"), ("Miami", "America/New_York"), ("Orlando", "America/New_York"),
        ("Tampa", "America/New_York"), ("Charlotte", "America/New_York"), ("Raleigh", "America/New_York"),
        ("Pittsburgh", "America/New_York"), ("Cleveland", "America/New_York"), ("Columbus", "America/New_York"),
        ("Cincinnati", "America/New_York"), ("Baltimore", "America/New_York"),
        ("Ottawa", "America/Toronto"), ("Quebec City", "America/Toronto"), ("Calgary", "America/Edmonton"),
        ("Guadalajara", "America/Mexico_City"), ("Rio de Janeiro", "America/Sao_Paulo"),
        ("Brasília", "America/Sao_Paulo"), ("Medellín", "America/Bogota"), ("Quito", "America/Guayaquil"),
        ("Edinburgh", "Europe/London"), ("Glasgow", "Europe/London"), ("Manchester", "Europe/London"),
        ("Birmingham", "Europe/London"), ("Leeds", "Europe/London"), ("Bristol", "Europe/London"),
        ("Cambridge", "Europe/London"), ("Oxford", "Europe/London"), ("Cardiff", "Europe/London"),
        ("Belfast", "Europe/London"), ("Munich", "Europe/Berlin"), ("Hamburg", "Europe/Berlin"),
        ("Frankfurt", "Europe/Berlin"), ("Cologne", "Europe/Berlin"), ("Stuttgart", "Europe/Berlin"),
        ("Düsseldorf", "Europe/Berlin"), ("Leipzig", "Europe/Berlin"), ("Geneva", "Europe/Zurich"),
        ("Basel", "Europe/Zurich"), ("Bern", "Europe/Zurich"), ("Lyon", "Europe/Paris"),
        ("Marseille", "Europe/Paris"), ("Toulouse", "Europe/Paris"), ("Nice", "Europe/Paris"),
        ("Barcelona", "Europe/Madrid"), ("Valencia", "Europe/Madrid"), ("Seville", "Europe/Madrid"),
        ("Porto", "Europe/Lisbon"), ("Milan", "Europe/Rome"), ("Naples", "Europe/Rome"), ("Turin", "Europe/Rome"),
        ("Florence", "Europe/Rome"), ("Venice", "Europe/Rome"), ("Rotterdam", "Europe/Amsterdam"),
        ("The Hague", "Europe/Amsterdam"), ("Eindhoven", "Europe/Amsterdam"), ("Antwerp", "Europe/Brussels"),
        ("Gothenburg", "Europe/Stockholm"), ("Malmö", "Europe/Stockholm"), ("Kraków", "Europe/Warsaw"),
        ("Gdańsk", "Europe/Warsaw"), ("Wrocław", "Europe/Warsaw"), ("Brno", "Europe/Prague"),
        ("St. Petersburg", "Europe/Moscow"), ("Ankara", "Europe/Istanbul"), ("Lviv", "Europe/Kyiv"),
        ("Tel Aviv", "Asia/Jerusalem"), ("Haifa", "Asia/Jerusalem"), ("Abu Dhabi", "Asia/Dubai"),
        ("Doha", "Asia/Qatar"), ("Jeddah", "Asia/Riyadh"), ("Alexandria", "Africa/Cairo"),
        ("Marrakesh", "Africa/Casablanca"), ("Cape Town", "Africa/Johannesburg"), ("Durban", "Africa/Johannesburg"),
        ("Pretoria", "Africa/Johannesburg"), ("Abuja", "Africa/Lagos"), ("Mombasa", "Africa/Nairobi"),
        ("Mumbai", "Asia/Kolkata"), ("New Delhi", "Asia/Kolkata"), ("Bengaluru", "Asia/Kolkata"),
        ("Chennai", "Asia/Kolkata"), ("Hyderabad", "Asia/Kolkata"), ("Pune", "Asia/Kolkata"),
        ("Ahmedabad", "Asia/Kolkata"), ("Islamabad", "Asia/Karachi"), ("Lahore", "Asia/Karachi"),
        ("Beijing", "Asia/Shanghai"), ("Shenzhen", "Asia/Shanghai"), ("Guangzhou", "Asia/Shanghai"),
        ("Chengdu", "Asia/Shanghai"), ("Hangzhou", "Asia/Shanghai"), ("Hanoi", "Asia/Bangkok"),
        ("Chiang Mai", "Asia/Bangkok"), ("Cebu", "Asia/Manila"), ("Bali", "Asia/Makassar"),
        ("Busan", "Asia/Seoul"), ("Osaka", "Asia/Tokyo"), ("Kyoto", "Asia/Tokyo"), ("Yokohama", "Asia/Tokyo"),
        ("Sapporo", "Asia/Tokyo"), ("Fukuoka", "Asia/Tokyo"), ("Canberra", "Australia/Sydney"),
        ("Gold Coast", "Australia/Brisbane"), ("Wellington", "Pacific/Auckland"),
        ("Christchurch", "Pacific/Auckland"),
    ]

    /// Everyday names, former names, and names in other languages. The keys are the index's own names.
    private static let aliases: [String: [String]] = [
        "New York": ["nyc", "new york city", "manhattan", "brooklyn", "nova york", "nueva york", "nova iorque"],
        "San Francisco": ["san fran", "frisco"], "Washington": ["washington dc"], "Philadelphia": ["philly"],
        "Las Vegas": ["vegas"], "Mexico City": ["cdmx", "cidade do mexico", "ciudad de mexico"],
        "Ho Chi Minh City": ["saigon"], "Bengaluru": ["bangalore"], "Mumbai": ["bombay"], "Chennai": ["madras"],
        "New Delhi": ["delhi"], "Kolkata": ["calcutta"], "Kathmandu": ["katmandu"], "Yangon": ["rangoon"],
        "Kyiv": ["kiev"], "Nuuk": ["godthab"], "Chuuk": ["truk"], "Pohnpei": ["ponape"], "Kanton": ["enderbury"],
        "Uzhhorod": ["uzhgorod"], "Zaporizhzhia": ["zaporozhye"], "Beijing": ["peking", "pequim", "pequin"],
        "Guangzhou": ["canton"], "Busan": ["pusan"], "Bali": ["denpasar"], "Macau": ["macao"],
        "London": ["londres", "londra"], "Lisbon": ["lisboa"], "Rome": ["roma"],
        "Moscow": ["moscou", "moscovo", "moskau", "\u{43C}\u{43E}\u{441}\u{43A}\u{432}\u{430}"],
        "Tokyo": ["toquio", "tokio"], "Geneva": ["genebra", "genf", "geneve"], "Vienna": ["viena", "wien"],
        "Copenhagen": ["copenhague", "kopenhagen", "kobenhavn"], "Prague": ["praga", "prag", "praha"],
        "Athens": ["atenas", "athen"], "Warsaw": ["varsovia", "warschau", "warszawa"],
        "Brussels": ["bruxelas", "brussel", "bruxelles"], "Zürich": ["zurique"],
        "Munich": ["munique", "munchen"], "Cologne": ["colonia", "koln"], "Stockholm": ["estocolmo"],
        "Hamburg": ["hamburgo"], "Milan": ["mailand", "milano"], "The Hague": ["den haag"],
        "Nice": ["nizza"], "Bucharest": ["bukarest"], "UTC": ["greenwich"],
    ]

    private static let codes: [String: [String]] = [
        "New York": ["ny", "et", "est", "edt", "eastern"], "Chicago": ["ct", "cst", "cdt", "central"],
        "Denver": ["mt", "mst", "mdt", "mountain"], "Los Angeles": ["la", "pt", "pst", "pdt", "pacific"],
        "San Francisco": ["sf"], "Washington": ["dc"], "New Orleans": ["nola"], "London": ["bst", "uk"],
        "UTC": ["gmt", "zulu"], "Berlin": ["cet", "cest"], "Athens": ["eet", "eest"], "Moscow": ["msk"],
        "Kolkata": ["ist"], "Hong Kong": ["hk", "hkt"], "Kuala Lumpur": ["kl"], "Singapore": ["sgt"],
        "Tokyo": ["jst"], "Seoul": ["kst"], "Sydney": ["aest", "aedt"], "Honolulu": ["hst"], "Anchorage": ["akst"],
        "Ho Chi Minh City": ["hcmc"], "Dubai": ["gst"],
    ]

    /// Zone cities that come first among equal matches ("lo": London and Los Angeles before Lomé).
    private static let major: Set<String> = [
        "New York", "Los Angeles", "Chicago", "Denver", "Phoenix", "Detroit", "Anchorage", "Honolulu", "Toronto",
        "Vancouver", "Montreal", "Mexico City", "São Paulo", "Buenos Aires", "Bogotá", "Lima", "Santiago", "Caracas",
        "London", "Dublin", "Paris", "Berlin", "Madrid", "Rome", "Amsterdam", "Brussels", "Zürich", "Vienna",
        "Stockholm", "Copenhagen", "Oslo", "Helsinki", "Lisbon", "Warsaw", "Prague", "Budapest", "Athens",
        "Bucharest", "Kyiv", "Moscow", "Istanbul", "Cairo", "Lagos", "Nairobi", "Johannesburg", "Casablanca",
        "Dubai", "Riyadh", "Jerusalem", "Tehran", "Karachi", "Kolkata", "Dhaka", "Bangkok", "Jakarta", "Singapore",
        "Kuala Lumpur", "Hong Kong", "Shanghai", "Taipei", "Seoul", "Tokyo", "Manila", "Ho Chi Minh City", "Perth",
        "Adelaide", "Brisbane", "Sydney", "Melbourne", "Auckland",
    ]
}
