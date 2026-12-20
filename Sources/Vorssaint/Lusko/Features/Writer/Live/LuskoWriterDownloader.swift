// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-2 (docs/lusko/WPW-WRITER.md §3.2). The one-time model download, the ONLY network use Writer has.
//
//   * Starts only when something calls `start()` (the settings button in WPW-3, `--writer-download` today).
//   * A model is one or two files (the weights, and a vision projector when it has one). They are fetched in that order,
//     and a file already in place is skipped, so an install that has only its weights downloads only the projector.
//   * Resumable: bytes land in `<file>.partial`; a later run asks for `Range: bytes=<size>-`, and the server's
//     answer is checked before a single byte is appended (LuskoWriterDownloadPlan.interpret).
//   * Verified: size and SHA-256 are checked on each finished file; a mismatch deletes it and reports it. The rename
//     to the final name is atomic, so a half-written file can never look ready.
//   * Honest errors: huggingface.co unreachable, not enough disk space, wrong size, wrong hash, each with a plain sentence.
//   * Progress hooks: `onProgress` (throttled to 4 per second, over the bytes of every file) and `onFinish`, both on an arbitrary queue.
//
// Nothing in here sees typed text. Ephemeral session: no cookies, no cache, no credentials.

import Foundation

final class LuskoWriterDownloader: NSObject, URLSessionDataDelegate {
    struct Progress: Equatable {
        var bytesDone: Int64
        var bytesTotal: Int64
        var bytesPerSecond: Double
        var fraction: Double { bytesTotal > 0 ? Double(bytesDone) / Double(bytesTotal) : 0 }
    }

    var onProgress: ((Progress) -> Void)?
    var onFinish: ((Result<URL, LuskoWriterDownloadError>) -> Void)?

    private let manifest: LuskoWriterModelManifest
    private let paths: LuskoWriterModelPaths
    private let queue = DispatchQueue(label: "cloud.noet.lusko.writer.download")
    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var handle: FileHandle?
    /// Index into `manifest.files` of the file being fetched now.
    private var index = 0
    /// Bytes of the files finished before the current one, so progress is over the whole model.
    private var doneBefore: Int64 = 0
    private var offset: Int64 = 0
    private var written: Int64 = 0
    private var retriedFromZero = false
    private var restarting = false
    private var lastReport = Date.distantPast
    private var startedAt = Date()
    private var finished = false
    private var failure: LuskoWriterDownloadError?

    private var current: LuskoWriterModelFile { manifest.files[index] }

    init(manifest: LuskoWriterModelManifest = .current, paths: LuskoWriterModelPaths) {
        self.manifest = manifest
        self.paths = paths
    }

    // MARK: control

    func start() {
        queue.async { self.begin(fromZero: false) }
    }

    func cancel() {
        queue.async {
            self.failure = .cancelled
            self.task?.cancel()
        }
    }

    /// Blocks the caller until the download finishes. For the CLI and tests; never call it on the main thread of the app.
    static func runBlocking(manifest: LuskoWriterModelManifest = .current, paths: LuskoWriterModelPaths,
                            onProgress: ((Progress) -> Void)? = nil) -> Result<URL, LuskoWriterDownloadError> {
        let downloader = LuskoWriterDownloader(manifest: manifest, paths: paths)
        let done = DispatchSemaphore(value: 0)
        var outcome: Result<URL, LuskoWriterDownloadError> = .failure(.cancelled)
        downloader.onProgress = onProgress
        downloader.onFinish = { outcome = $0; done.signal() }
        downloader.start()
        done.wait()
        return outcome
    }

    // MARK: flow (all on `queue`)

    private func begin(fromZero: Bool) {
        let fm = FileManager.default
        do {
            try LuskoWriterModelStore.prepareDirectories(paths: paths, fileManager: fm)
        } catch { return finish(.failure(.io("could not create \(paths.modelsDirectory.path)"))) }

        // Every file already in place counts as done; the first one that is not becomes the file to fetch.
        while index < manifest.files.count,
              LuskoWriterModelStore.state(of: current, paths: paths, fileManager: fm).isReady {
            doneBefore += current.sizeBytes
            index += 1
            retriedFromZero = false
        }
        if index >= manifest.files.count { return finish(.success(paths.modelFile(manifest))) }

        let file = current
        let state = LuskoWriterModelStore.state(of: file, paths: paths, fileManager: fm)
        if case .wrongSize = state { try? fm.removeItem(at: paths.modelFile(file)) }

        let partial = paths.partialFile(file)
        if case .partial(let bytes) = state, bytes == file.sizeBytes, !fromZero {
            return verifyAndInstall()      // an earlier run fetched every byte but stopped before verifying
        }
        var partialBytes: Int64? = nil
        if !fromZero, case .partial(let bytes) = state { partialBytes = bytes }
        offset = LuskoWriterDownloadPlan.resumeOffset(partialBytes: partialBytes, expected: file.sizeBytes)
        if offset == 0 { try? fm.removeItem(at: partial) }

        let remaining = manifest.totalBytes - doneBefore - offset
        if let available = availableBytes(), !LuskoWriterDownloadPlan.hasRoom(availableBytes: available, remainingBytes: remaining) {
            return finish(.failure(.notEnoughSpace(neededBytes: LuskoWriterDownloadPlan.neededBytes(remainingBytes: remaining),
                                                   availableBytes: available)))
        }
        if !fm.fileExists(atPath: partial.path) { fm.createFile(atPath: partial.path, contents: nil, attributes: [.posixPermissions: 0o600]) }
        guard let handle = try? FileHandle(forWritingTo: partial) else { return finish(.failure(.io("could not open the partial file"))) }
        do { try handle.seekToEnd() } catch { return finish(.failure(.io("could not append to the partial file"))) }
        self.handle = handle
        written = offset
        startedAt = Date()

        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 6 * 60 * 60
        configuration.waitsForConnectivity = false
        configuration.httpShouldSetCookies = false
        configuration.httpAdditionalHeaders = ["Accept-Encoding": "identity"]
        let delegateQueue = OperationQueue()
        delegateQueue.underlyingQueue = queue
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: delegateQueue)
        var request = URLRequest(url: file.url)
        if let range = LuskoWriterDownloadPlan.rangeHeader(offset: offset) { request.setValue(range, forHTTPHeaderField: "Range") }
        task = session?.dataTask(with: request)
        task?.resume()
    }

    private func availableBytes() -> Int64? {
        let probe = paths.modelsDirectory
        let values = try? probe.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    private func finish(_ result: Result<URL, LuskoWriterDownloadError>) {
        guard !finished else { return }
        finished = true
        try? handle?.close()
        handle = nil
        session?.invalidateAndCancel()
        session = nil
        onFinish?(result)
    }

    // MARK: URLSessionDataDelegate

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse else { failure = .badStatus(0); return completionHandler(.cancel) }
        let rangeStart = LuskoWriterDownloadPlan.contentRangeStart(http.value(forHTTPHeaderField: "Content-Range"))
        switch LuskoWriterDownloadPlan.interpret(status: http.statusCode, requestedOffset: offset, contentRangeStart: rangeStart) {
        case .fail(let error):
            failure = error
            completionHandler(.cancel)
        case .restart where http.statusCode == 200:
            // The server ignored Range and is sending the whole file: start the file over.
            try? handle?.truncate(atOffset: 0)
            try? handle?.seek(toOffset: 0)
            offset = 0
            written = 0
            completionHandler(.allow)
        case .restart:
            // A mismatched 206 or a 416: the partial file cannot be trusted. Ask again from the beginning, once.
            guard !retriedFromZero else { failure = .badStatus(http.statusCode); return completionHandler(.cancel) }
            retriedFromZero = true
            failure = nil
            restarting = true
            completionHandler(.cancel)
            queue.async {
                try? self.handle?.close()
                self.handle = nil
                self.session?.invalidateAndCancel()
                self.session = nil
                self.restarting = false
                self.begin(fromZero: true)
            }
        case .append:
            completionHandler(.allow)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        do { try handle?.write(contentsOf: data) } catch {
            failure = .io("could not write the model to disk")
            dataTask.cancel()
            return
        }
        written += Int64(data.count)
        let now = Date()
        if now.timeIntervalSince(lastReport) >= 0.25 {
            lastReport = now
            let elapsed = max(0.001, now.timeIntervalSince(startedAt))
            onProgress?(Progress(bytesDone: doneBefore + written, bytesTotal: manifest.totalBytes,
                                 bytesPerSecond: Double(written - offset) / elapsed))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        // A restart in flight replaced this session; its cancellation is not a result.
        guard !restarting, session === self.session, !finished else { return }
        if let failure { return finish(.failure(failure)) }
        if let error {
            let code = (error as? URLError)?.code.rawValue ?? (error as NSError).code
            return finish(.failure(LuskoWriterDownloadError.classify(urlErrorCode: code, host: current.url.host ?? manifest.host)))
        }
        try? handle?.close()
        handle = nil
        onProgress?(Progress(bytesDone: doneBefore + written, bytesTotal: manifest.totalBytes, bytesPerSecond: 0))
        verifyAndInstall()
    }

    /// Size and hash of the finished partial file, then the atomic rename. A bad file is deleted, never kept. After a good
    /// file the next one is fetched; after the last, `finish` reports the weights' final path.
    private func verifyAndInstall() {
        let file = current
        let partial = paths.partialFile(file)
        switch LuskoWriterModelVerifier.verify(partial, against: file) {
        case .ok:
            let final = paths.modelFile(file)
            do {
                if FileManager.default.fileExists(atPath: final.path) { try FileManager.default.removeItem(at: final) }
                try FileManager.default.moveItem(at: partial, to: final)      // same directory: an atomic rename
            } catch { return finish(.failure(.io("could not move the verified model into place"))) }
            doneBefore += file.sizeBytes
            index += 1
            retriedFromZero = false
            session?.finishTasksAndInvalidate()
            session = nil
            begin(fromZero: false)
        case .sizeMismatch(let expected, let got):
            try? FileManager.default.removeItem(at: partial)
            finish(.failure(.sizeMismatch(expected: expected, got: got)))
        case .hashMismatch:
            try? FileManager.default.removeItem(at: partial)
            finish(.failure(.hashMismatch))
        case .unreadable:
            finish(.failure(.io("could not read the downloaded file back")))
        }
    }
}
