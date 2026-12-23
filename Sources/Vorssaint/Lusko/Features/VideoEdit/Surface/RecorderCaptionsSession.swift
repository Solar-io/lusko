// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The captions panel's work: asking the transcriber, turning its words into lines in the edit document, and editing them. Owned by
// the editor model, so reading the speech goes on while the side panel shows something else.

import Foundation

final class RecorderCaptionsSession: ObservableObject {
    enum Phase: Equatable {
        case idle
        case working
        /// The language has to be downloaded; nothing happens until the person says so.
        case askDownload
        case downloading
        case failed(RecorderTranscriber.Failure)
    }

    /// One line as the list shows it.
    struct Row: Identifiable, Equatable {
        let line: RecorderCaptions.Line
        /// The words of the line that survive the edit; empty for a typed line.
        let spoken: String
        var id: UUID { line.id }
        var text: String { line.editedText ?? spoken }
    }

    @Published private(set) var phase = Phase.idle
    @Published private(set) var languages: [Locale] = []
    @Published var languageID = ""
    @Published var selectedLine: UUID?
    /// Words read for another tool, without putting captions on the video. Not part of the edit.
    @Published private(set) var heard: String?
    private var addsLines = true

    private unowned let model: RecorderEditorModel
    private var task: Task<Void, Never>?
    private var cachedRows: (key: RowsKey, rows: [Row])?
    /// The language chosen last, while the app runs.
    private static var lastLanguageID: String?

    init(model: RecorderEditorModel) {
        self.model = model
    }

    deinit { task?.cancel() }

    var language: Locale { Locale(identifier: languageID.isEmpty ? Locale.current.identifier : languageID) }

    func loadLanguages() {
        guard languages.isEmpty else { return }
        Task { @MainActor [weak self] in
            let all = await RecorderTranscriber.languages()
            guard let self else { return }
            let english = Locale(identifier: "en")
            self.languages = all.sorted {
                (english.localizedString(forIdentifier: $0.identifier) ?? $0.identifier)
                    < (english.localizedString(forIdentifier: $1.identifier) ?? $1.identifier)
            }
            self.languageID = Self.preferred(among: self.languages, wanted: Self.lastLanguageID ?? Locale.current.identifier)
        }
    }

    /// The exact language and region, else the language anywhere, else English.
    private static func preferred(among all: [Locale], wanted: String) -> String {
        let want = Locale(identifier: wanted)
        let code = want.language.languageCode?.identifier
        let region = want.region?.identifier
        let match = all.first { $0.language.languageCode?.identifier == code && $0.region?.identifier == region }
            ?? all.first { $0.language.languageCode?.identifier == code && $0.region?.identifier == "US" }
            ?? all.first { $0.language.languageCode?.identifier == code }
            ?? all.first { $0.identifier(.bcp47) == "en-US" }
        return (match ?? all.first)?.identifier ?? wanted
    }

    // MARK: - From speech

    func make(addingLines: Bool = true) {
        addsLines = addingLines
        run(downloading: false)
    }

    /// The person agreed to the download, which uses the network.
    func download() {
        run(downloading: true)
    }

    func cancel() {
        task?.cancel()
        task = nil
        phase = .idle
    }

    private func run(downloading: Bool) {
        task?.cancel()
        let language = language
        let asset = model.sourceAsset
        Self.lastLanguageID = languageID
        phase = downloading ? .downloading : .working
        task = Task { @MainActor [weak self] in
            do {
                if downloading {
                    try await RecorderTranscriber.install(language)
                } else {
                    switch await RecorderTranscriber.readiness(for: language) {
                    case .ready: break
                    case .needsDownload:
                        if !Task.isCancelled { self?.phase = .askDownload }
                        return
                    case .unsupported: throw RecorderTranscriber.Failure.unsupported
                    case .notAllowed: throw RecorderTranscriber.Failure.notAllowed
                    }
                }
                try Task.checkCancellation()
                self?.phase = .working
                let transcript = try await RecorderTranscriber.transcribe(asset, language: language)
                try Task.checkCancellation()
                try self?.take(transcript)
                self?.phase = .idle
            } catch {
                guard !Task.isCancelled else { return }
                self?.phase = .failed(error as? RecorderTranscriber.Failure ?? .failed(error.localizedDescription))
            }
        }
    }

    /// New words replace the lines that came from speech, as one step of undo. Typed lines stay.
    private func take(_ transcript: RecorderTranscript) throws {
        let name = RecorderTranscript.newFileName()
        try transcript.write(named: name, in: model.take.folder)
        guard addsLines else {
            heard = name
            return
        }
        var next = model.document
        next.captions.transcript = name
        next.captions.lines = (next.captions.lines.filter { $0.wordCount == 0 } + transcript.captionLines())
            .sorted { $0.start < $1.start }
        next.captions.shown = true
        selectedLine = nil
        model.document = next
    }

    // MARK: - Lines

    private struct RowsKey: Equatable {
        let captions: RecorderCaptions
        let kept: [ClosedRange<Double>]
    }

    /// The lines still in the edited video. Asked for on every tick of the player, so kept until the edit changes.
    func rows() -> [Row] {
        let document = model.document
        // In the recording's order, so a line split between moved parts is listed once with all its words.
        let key = RowsKey(captions: document.captions,
                          kept: document.keptRanges(duration: model.duration).sorted { $0.lowerBound < $1.lowerBound })
        if let cachedRows, cachedRows.key == key { return cachedRows.rows }
        // Without what was typed, so a line emptied or not yet typed is listed too.
        var probe = key.captions
        for index in probe.lines.indices { probe.lines[index].editedText = probe.lines[index].wordCount == 0 ? "-" : nil }
        let cues = RecorderCaptionCue.cues(for: probe,
                                           transcript: .load(for: document.captions, in: model.take.folder),
                                           kept: key.kept)
        let spoken = Dictionary(cues.map { ($0.id, $0.text) }, uniquingKeysWith: { first, _ in first })
        let rows = key.captions.lines.compactMap { line in
            spoken[line.id].map { Row(line: line, spoken: line.wordCount == 0 ? "" : $0) }
        }
        cachedRows = (key, rows)
        return rows
    }

    /// A change of its own for undo, even while a text field still has the focus.
    func change(_ apply: (inout RecorderCaptions) -> Void) {
        model.endDrag()
        write(apply)
    }

    private func write(_ apply: (inout RecorderCaptions) -> Void) {
        var next = model.document
        apply(&next.captions)
        model.document = next
    }

    func addAtPlayhead() {
        // Lines are in the recording's time, not the finished video's.
        let start = max(0, min(model.sourceTime, model.duration - RecorderCaptions.minimumLength))
        let line = RecorderCaptions.Line(start: start,
                                         end: min(model.duration, start + RecorderCaptions.typedLength),
                                         editedText: "")
        model.pause()
        change { captions in
            captions.shown = true
            captions.lines.append(line)
            captions.lines.sort { $0.start < $1.start }
        }
        selectedLine = line.id
    }

    func select(_ row: Row) {
        selectedLine = row.id
        model.pause()
        // Just inside the line, so the picture shows it.
        model.seek(to: row.line.start + 0.02)
    }

    /// Typing shows at once. The field's focus makes it one step of undo.
    func type(_ text: String, in id: UUID) {
        write { captions in
            guard let index = captions.lines.firstIndex(where: { $0.id == id }) else { return }
            captions.lines[index].editedText = text
        }
    }

    /// A spoken line left empty, or as it was heard, follows its words again.
    func finishTyping(in id: UUID) {
        if let row = rows().first(where: { $0.id == id }), row.line.wordCount > 0, let typed = row.line.editedText,
           typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || typed == row.spoken {
            change { captions in
                guard let index = captions.lines.firstIndex(where: { $0.id == id }) else { return }
                captions.lines[index].editedText = nil
            }
        }
        model.endDrag()
    }

    func nudge(_ id: UUID, start: Double = 0, end: Double = 0) {
        guard let line = model.document.captions.lines.first(where: { $0.id == id }) else { return }
        let duration = model.duration
        change {
            $0.moveEdge(of: id,
                        start: start == 0 ? nil : line.start + start,
                        end: end == 0 ? nil : line.end + end,
                        duration: duration)
        }
    }

    func delete(_ id: UUID) {
        if selectedLine == id { selectedLine = nil }
        change { $0.lines.removeAll { $0.id == id } }
    }

    func removeAll() {
        selectedLine = nil
        change { captions in
            captions.lines = []
            captions.transcript = nil
        }
    }
}
