// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// One-time codes: the import entry point and the review step's data (WPO-OTP §4.3, §11 Track C). Foundation only,
// test-linked. Track B draws `LuskoOTPImportReview`; nothing here touches the Keychain, the pasteboard or the screen.

import Foundation

enum LuskoOTPImport {
    /// Routes pasted or scanned text to the `otpauth://` or `otpauth-migration://` parser.
    static func parse(_ text: String) -> Result<LuskoOTPImportBatch, LuskoOTPImportError> {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return .failure(.empty) }
        if trimmed.utf8.count > LuskoOTPMigration.maxBytes { return .failure(.tooLarge) }
        let lowered = trimmed.prefix(32).lowercased()
        if lowered.hasPrefix("otpauth-migration:") { return LuskoOTPMigration.parse(trimmed) }
        if lowered.hasPrefix("otpauth:") {
            return LuskoOTPURI.parse(trimmed).map { LuskoOTPImportBatch(drafts: [$0]) }
        }
        return .failure(.notAnOTPLink)
    }

    /// The clipboard text worth prefilling the paste field with: a setup link (`otpauth://` or `otpauth-migration://`,
    /// trimmed) and nothing else. Anything else, or an oversized value, is nil.
    static func setupLink(fromClipboard text: String?) -> String? {
        guard let text else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.utf8.count <= LuskoOTPMigration.maxBytes else { return nil }
        let lowered = trimmed.prefix(32).lowercased()
        return lowered.hasPrefix("otpauth://") || lowered.hasPrefix("otpauth-migration://") ? trimmed : nil
    }

    /// What a scan of a screen region found. The QR scanner decodes payloads and passes them here; none of this text is
    /// ever copied, logged or shown.
    enum ScanOutcome: Equatable {
        /// One entry per payload that was a valid setup link, in the order found.
        case batches([LuskoOTPImportBatch])
        /// No QR code in the region.
        case noCode
        /// QR codes were found but none of them is a setup link (a web address, say).
        case notOTP
        /// A setup link was found and refused. Carries the first reason.
        case failed(LuskoOTPImportError)
    }

    static func interpret(payloads: [String]) -> ScanOutcome {
        if payloads.isEmpty { return .noCode }
        var batches: [LuskoOTPImportBatch] = []
        var firstFailure: LuskoOTPImportError?
        for payload in payloads {
            switch parse(payload) {
            case .success(let batch): batches.append(batch)
            case .failure(.notAnOTPLink), .failure(.empty): continue
            case .failure(let error): if firstFailure == nil { firstFailure = error }
            }
        }
        if !batches.isEmpty { return .batches(batches) }
        if let firstFailure { return .failed(firstFailure) }
        return .notOTP
    }
}

/// The review list before anything is saved. One row per account found, with those already stored (or repeated in
/// this import) turned off by default. Several migration QR codes feed one review through `add`.
struct LuskoOTPImportReview: Equatable {
    struct Row: Equatable, Identifiable {
        let id: UUID
        var draft: LuskoOTPDraft
        /// Same issuer and account name as one already stored, or the same key as a stored or earlier account.
        var isDuplicate: Bool
        /// Whether Save adds it. Duplicates start off; the user may turn one on.
        var isSelected: Bool
    }

    private(set) var rows: [Row] = []
    private(set) var skipped: [LuskoOTPSkippedEntry] = []
    /// Positions of the migration batches seen so far, so the screen can say "batch 1 of 3".
    private(set) var lastBatchIndex: Int?
    private(set) var batchSize: Int?
    private(set) var seenBatchIndexes: Set<Int> = []

    init() {}

    var isEmpty: Bool { rows.isEmpty && skipped.isEmpty }
    var selectedDrafts: [LuskoOTPDraft] { rows.filter(\.isSelected).map(\.draft) }
    var duplicateCount: Int { rows.filter(\.isDuplicate).count }
    /// More codes are expected: a migration export says it has `batchSize` codes and fewer have been added.
    var missingBatches: [Int] {
        guard let size = batchSize else { return [] }
        return (0..<min(size, LuskoOTPMigration.maxBatchSize)).filter { !seenBatchIndexes.contains($0) }
    }

    /// Adds one parsed batch. `existing` is the stored account list (attributes only). `storedSecret` reads one stored
    /// key for the same-key check; pass nil to compare names only, so the review reads no secret.
    mutating func add(_ batch: LuskoOTPImportBatch, existing: [LuskoOTPAccount],
                      storedSecret: ((String) -> LuskoOTPSecret?)? = nil) {
        for draft in batch.drafts {
            let sameName = existing.contains { Self.sameName($0.issuer, $0.accountName, draft.issuer, draft.accountName) }
            let sameKey = existing.contains { storedSecret?($0.id) == draft.secret }
            let repeated = rows.contains {
                $0.draft.secret == draft.secret || Self.sameName($0.draft.issuer, $0.draft.accountName,
                                                                  draft.issuer, draft.accountName)
            }
            let duplicate = sameName || sameKey || repeated
            rows.append(Row(id: UUID(), draft: draft, isDuplicate: duplicate, isSelected: !duplicate))
        }
        skipped.append(contentsOf: batch.skipped)
        if let index = batch.batchIndex, let size = batch.batchSize,
           (1...LuskoOTPMigration.maxBatchSize).contains(size), (0..<size).contains(index) {
            seenBatchIndexes.insert(index)
            lastBatchIndex = index
            batchSize = size
        }
    }

    mutating func setSelected(_ selected: Bool, id: UUID) {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
        rows[index].isSelected = selected
    }

    private static func sameName(_ issuerA: String, _ nameA: String, _ issuerB: String, _ nameB: String) -> Bool {
        func key(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        return key(issuerA) == key(issuerB) && key(nameA) == key(nameB)
    }
}
