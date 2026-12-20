// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Currency and crypto answers for the command bar: "1BTC", "0.5 btc",
/// "100k USD to EUR", "ETH". Like the calculator it is deliberately strict: a
/// query only counts when it ends in a known three-letter code and whatever
/// is in front of the code is a plain amount, so ordinary words never turn
/// into a price. Rates are looked up from a table passed in, which keeps this
/// file a pure function the tests can feed a made-up table.
enum CommandBarCurrency {
    struct Request: Equatable {
        let amount: Double
        let from: String
        let to: String
    }

    struct Result: Equatable {
        let formatted: String
        let value: Double
    }

    /// Major fiat currencies. Left out on purpose: codes that are also English
    /// words (TRY, ALL, MAD), which would answer "10 try".
    static let fiat: Set<String> = [
        "USD", "EUR", "GBP", "JPY", "CAD", "AUD", "CHF", "CNY", "INR", "MXN", "BRL",
        "KRW", "SEK", "NOK", "DKK", "NZD", "PLN", "SGD", "HKD", "ZAR", "AED",
    ]
    static let crypto: Set<String> = ["BTC", "ETH", "SOL"]
    static var supported: Set<String> { fiat.union(crypto) }

    /// The Mac's own currency when it is one we can price, otherwise USD.
    static func localCurrency(locale: Locale = .current) -> String {
        let code = locale.currency?.identifier.uppercased() ?? "USD"
        return fiat.contains(code) ? code : "USD"
    }

    /// Reads "<amount><code>", "<amount> <code> to <code>" or a bare crypto
    /// code. The target defaults to `localCurrency`. Nil when the text is
    /// anything else, or when the two sides are the same currency.
    static func parse(_ input: String,
                      localCurrency: String = CommandBarCurrency.localCurrency(),
                      decimalSeparator: String = Locale.current.decimalSeparator ?? ".",
                      groupingSeparator: String = Locale.current.groupingSeparator ?? ",") -> Request? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 60 else { return nil }
        var words = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
        var target = localCurrency
        if words.count >= 3,
           CommandBarUnits.conversionWords.contains(words[words.count - 2].lowercased()) {
            let named = words[words.count - 1].uppercased()
            guard supported.contains(named) else { return nil }
            target = named
            words.removeLast(2)
        }
        let left = words.joined(separator: " ")
        // The code is the last three letters; one magnitude suffix may sit
        // between the number and the code ("1kBTC").
        let run = String(left.reversed().prefix { $0.isLetter }.reversed())
        guard run.count >= 3 else { return nil }
        let code = String(run.suffix(3)).uppercased()
        guard supported.contains(code) else { return nil }
        let prefix = run.dropLast(3)
        guard prefix.isEmpty || (prefix.count == 1 && CommandBarMath.magnitudeMultiplier(prefix.first!) != nil)
        else { return nil }
        let amountText = String(left.dropLast(3)).trimmingCharacters(in: .whitespaces)

        let amount: Double
        if amountText.isEmpty {
            // A bare code answers only for crypto, and only when it reads as
            // a ticker: "ETH" or "eth", never a lowercase word like "sol".
            guard crypto.contains(code), left == left.uppercased() || ["btc", "eth"].contains(left) else { return nil }
            amount = 1
        } else {
            guard amountText.contains(where: \.isNumber),
                  let evaluated = CommandBarMath.evaluate(amountText,
                                                          decimalSeparator: decimalSeparator,
                                                          groupingSeparator: groupingSeparator,
                                                          requiresCalculation: false)
            else { return nil }
            amount = evaluated.value
        }
        guard code != target else { return nil }
        return Request(amount: amount, from: code, to: target)
    }

    /// The converted amount, or nil when the text is not a currency query or a
    /// rate is missing. `rates` holds units of each currency per one US dollar.
    static func convert(_ input: String,
                        rates: [String: Double],
                        localCurrency: String = CommandBarCurrency.localCurrency(),
                        decimalSeparator: String = Locale.current.decimalSeparator ?? ".",
                        groupingSeparator: String = Locale.current.groupingSeparator ?? ",",
                        locale: Locale = .current) -> Result? {
        guard let request = parse(input,
                                  localCurrency: localCurrency,
                                  decimalSeparator: decimalSeparator,
                                  groupingSeparator: groupingSeparator),
              let from = rates[request.from], let to = rates[request.to],
              from > 0, to > 0
        else { return nil }
        let value = request.amount / from * to
        guard value.isFinite else { return nil }
        return Result(formatted: format(value, code: request.to, locale: locale), value: value)
    }

    private static func format(_ value: Double, code: String, locale: Locale) -> String {
        let formatter = NumberFormatter()
        formatter.locale = locale
        if crypto.contains(code) {
            formatter.numberStyle = .decimal
            formatter.minimumFractionDigits = 0
            formatter.maximumFractionDigits = 8
            return (formatter.string(from: NSNumber(value: value)) ?? "\(value)") + " " + code
        }
        formatter.numberStyle = .currency
        formatter.currencyCode = code
        if abs(value) < 1, value != 0 { formatter.maximumFractionDigits = max(formatter.maximumFractionDigits, 4) }
        return formatter.string(from: NSNumber(value: value)) ?? "\(value) \(code)"
    }
}

/// Fetches and keeps the rate table. The command bar never waits for it: a
/// query that names a currency asks for a refresh, the row appears when the
/// answer lands, and any failure just leaves the row out.
///
/// Source: Coinbase's public exchange-rates endpoint, which needs no key and
/// lists fiat and crypto together as units per one US dollar.
final class CommandBarCurrencyRates {
    static let endpoint = URL(string: "https://api.coinbase.com/v2/exchange-rates?currency=USD")!
    /// Older than this and a new query refreshes the table.
    static let freshFor: TimeInterval = 600
    /// A table older than this is not shown at all.
    static let usableFor: TimeInterval = 3600
    /// After a failed fetch, wait before asking again.
    static let retryAfterFailure: TimeInterval = 60

    /// Called on the main thread when a fetch ends, so the bar can refresh.
    var onResult: (() -> Void)?

    private var table: [String: Double] = [:]
    private var fetchedAt: Date?
    private var failedAt: Date?
    private var inFlight = false

    var isFetching: Bool { inFlight }

    init(initial: [String: Double] = [:], fetchedAt: Date? = nil) {
        table = initial
        self.fetchedAt = fetchedAt
    }

    /// The table, unless it is missing or too old to trust.
    func usableRates(now: Date = Date()) -> [String: Double]? {
        guard let fetchedAt, now.timeIntervalSince(fetchedAt) < Self.usableFor, !table.isEmpty else { return nil }
        return table
    }

    /// True when a fetch should start now.
    func needsRefresh(now: Date = Date()) -> Bool {
        guard !inFlight else { return false }
        if let failedAt, now.timeIntervalSince(failedAt) < Self.retryAfterFailure { return false }
        guard let fetchedAt else { return true }
        return now.timeIntervalSince(fetchedAt) >= Self.freshFor
    }

    func refreshIfNeeded(now: Date = Date()) {
        guard needsRefresh(now: now) else { return }
        inFlight = true
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 6
        configuration.timeoutIntervalForResource = 10
        configuration.httpCookieStorage = nil
        let session = URLSession(configuration: configuration)
        session.dataTask(with: Self.endpoint) { [weak self] data, response, _ in
            session.finishTasksAndInvalidate()
            let ok = (response as? HTTPURLResponse)?.statusCode == 200
            let parsed = ok ? data.flatMap(Self.parse) : nil
            DispatchQueue.main.async {
                guard let self else { return }
                self.inFlight = false
                if let parsed {
                    self.table = parsed
                    self.fetchedAt = Date()
                    self.failedAt = nil
                } else {
                    self.failedAt = Date()
                }
                self.onResult?()
            }
        }.resume()
    }

    /// Reads `{"data":{"currency":"USD","rates":{"BTC":"0.0000207",...}}}`,
    /// keeping only the currencies the bar understands. Nil unless the table
    /// is for US dollars and includes USD itself.
    static func parse(_ data: Data) -> [String: Double]? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let payload = object["data"] as? [String: Any],
              payload["currency"] as? String == "USD",
              let raw = payload["rates"] as? [String: Any]
        else { return nil }
        var table: [String: Double] = [:]
        for code in CommandBarCurrency.supported {
            if let text = raw[code] as? String, let rate = Double(text), rate > 0, rate.isFinite {
                table[code] = rate
            }
        }
        return table["USD"] == nil ? nil : table
    }
}
