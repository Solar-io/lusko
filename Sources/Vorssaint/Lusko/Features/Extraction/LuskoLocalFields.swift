// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Organizer, slice 1.3 (docs/lusko/PLAN-AI-ORGANIZER.md §4.2). Values found in a document's text with no AI:
// a document date (NSDataDetector, preferring one near words like "invoice date"), an amount and currency
// (pattern, preferring one near "total" or "amount due"), an invoice number, the last four digits of an account,
// and an organisation and a person (NLTagger). With no provider configured, templates render from these. A field
// that cannot be found is left nil, never made up. Test-linked.

import Foundation
import NaturalLanguage

enum LuskoLocalFields {
    static func extract(from text: String, now: Date = Date()) -> LuskoLocalFieldValues {
        // Only the start of a document names it; keep the work bounded.
        let sample = String(text.prefix(20_000))
        var values = LuskoLocalFieldValues()
        values.date = documentDate(in: sample)
        (values.amount, values.currency) = amount(in: sample)
        values.invoiceNumber = invoiceNumber(in: sample)
        values.account = accountLastFour(in: sample)
        (values.organization, values.person) = names(in: String(sample.prefix(3_000)))
        return values
    }

    // MARK: Date

    private static let dateWords = ["invoice date", "statement date", "statement period", "date of issue", "issued", "dated", "billing date", "date", "period", "due"]

    static func documentDate(in text: String) -> Date? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) else { return nil }
        let whole = NSRange(text.startIndex..., in: text)
        var candidates: [(date: Date, rank: Int)] = []
        detector.enumerateMatches(in: text, options: [], range: whole) { match, _, _ in
            guard let match, let date = match.date, let range = Range(match.range, in: text) else { return }
            let shown = String(text[range])
            // A bare time or weekday is not a document date: it needs a year or a month name.
            let hasYear = shown.range(of: #"\b(19|20)\d{2}\b"#, options: .regularExpression) != nil
            let hasMonth = shown.range(of: #"(?i)\b(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\b"#, options: .regularExpression) != nil
            guard hasYear || hasMonth else { return }
            let before = String(text[text.index(range.lowerBound, offsetBy: -min(32, text.distance(from: text.startIndex, to: range.lowerBound))) ..< range.lowerBound]).lowercased()
            let rank = dateWords.firstIndex { before.contains($0) } ?? dateWords.count
            candidates.append((date, rank))
        }
        // Closest keyword wins; among equals, the first in the document.
        return candidates.enumerated().min { ($0.element.rank, $0.offset) < ($1.element.rank, $1.offset) }?.element.date
    }

    // MARK: Amount

    private static let amountWords = ["amount due", "total due", "balance due", "grand total", "total", "amount", "balance"]
    private static let symbolCurrency: [Character: String] = ["$": "USD", "€": "EUR", "£": "GBP"]

    static func amount(in text: String) -> (String?, String?) {
        let pattern = #"(?:([$€£])\s?(\d{1,3}(?:,\d{3})+(?:\.\d{2})?|\d+(?:\.\d{2})?))|(?:(\d{1,3}(?:,\d{3})+\.\d{2}|\d+\.\d{2})\s?(USD|EUR|GBP|CAD|AUD|CHF|JPY))"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return (nil, nil) }
        var found: [(value: Double, text: String, currency: String, rank: Int, order: Int)] = []
        let whole = NSRange(text.startIndex..., in: text)
        for (order, match) in regex.matches(in: text, range: whole).enumerated() {
            func group(_ i: Int) -> String? { Range(match.range(at: i), in: text).map { String(text[$0]) } }
            let digits = (group(2) ?? group(3)) ?? ""
            let clean = digits.replacingOccurrences(of: ",", with: "")
            guard let value = Double(clean) else { continue }
            let currency = group(1).flatMap { $0.first.flatMap { symbolCurrency[$0] } } ?? group(4) ?? ""
            let start = Range(match.range, in: text)!.lowerBound
            let before = String(text[text.index(start, offsetBy: -min(40, text.distance(from: text.startIndex, to: start))) ..< start]).lowercased()
                .replacingOccurrences(of: "subtotal", with: "")
            let rank = amountWords.firstIndex { before.contains($0) } ?? amountWords.count
            found.append((value, clean.contains(".") ? clean : clean + ".00", currency, rank, order))
        }
        // Nearest keyword wins; with none, the largest amount (usually the total).
        let best = found.min { a, b in
            if a.rank != b.rank { return a.rank < b.rank }
            if a.rank == amountWords.count { return a.value != b.value ? a.value > b.value : a.order < b.order }
            return a.order < b.order
        }
        return (best?.text, best.flatMap { $0.currency.isEmpty ? nil : $0.currency })
    }

    // MARK: Numbers

    static func invoiceNumber(in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: #"(?i)\b(?:invoice|inv|receipt|order)\s*(?:#|no\.?|number|num\.?)?\s*[:#]?\s*([A-Z0-9][A-Z0-9\-_/]{2,24})"#) else { return nil }
        // Search again from one character after each start: "INVOICE\nInvoice No: INV-1" would otherwise let the
        // first word swallow the second, and "Invoice date" matches too. A real number has a digit.
        let whole = NSRange(text.startIndex..., in: text)
        var from = 0
        while from < whole.length, let match = regex.firstMatch(in: text, range: NSRange(location: from, length: whole.length - from)) {
            if let range = Range(match.range(at: 1), in: text), text[range].contains(where: \.isNumber) { return String(text[range]) }
            from = match.range.location + 1
        }
        return nil
    }

    static func accountLastFour(in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: #"(?i)\b(?:account|acct|card)\b[^\n\d]{0,30}(\d[\d \-]{2,30}\d)"#) else { return nil }
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range(at: 1), in: text) else { continue }
            let digits = text[range].filter(\.isNumber)
            if digits.count >= 4 { return String(digits.suffix(4)) }
        }
        return nil
    }

    // MARK: Names

    /// A run of capitalised words ending in a company word ("ACME Corporation", "Microsoft Corporation").
    private static let companyPattern = #"([A-Z][\w&.\-]*(?:\s+[A-Z&][\w&.\-]*){0,3}\s+(?:Inc\.?|LLC|Ltd\.?|Corp\.?|Corporation|Company|Co\.|GmbH|PLC|Bank|Group|Holdings|Limited))\b"#
    private static let notAnOrganization: Set<String> = ["invoice", "receipt", "statement", "order", "bill", "total", "date", "account", "payment"]

    static func names(in text: String) -> (organization: String?, person: String?) {
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = text
        var organization: String?, person: String?
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType, options: [.omitWhitespace, .omitPunctuation, .joinNames]) { tag, range in
            let name = String(text[range])
            if tag == .organizationName, organization == nil { organization = name }
            if tag == .personalName, person == nil { person = name }
            return organization == nil || person == nil
        }
        // A company word is a stronger signal than the tagger, which knows famous names but not "ACME Corporation".
        if let regex = try? NSRegularExpression(pattern: companyPattern), let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let range = Range(match.range(at: 1), in: text) {
            organization = String(text[range])
        } else if let found = organization, notAnOrganization.contains(found.lowercased()) {
            organization = nil
        }
        return (organization, person)
    }
}
