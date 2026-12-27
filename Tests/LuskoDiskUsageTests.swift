// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Disk Usage: the scanner on REAL temp trees (totals, symlinks, hard links, sparse files, permission denied, depth
// roll-up, protected folders, cancel, limits, progress), then the model, the chart geometry and the Trash guard.
// The model and layout cases are ported from Nolvi's usage tests (usage-parity.test.ts, usage.test.ts,
// usage-progress.test.ts, usage.test.ts for `du -sA` totals). Expected values are written out by hand.

import Darwin
import Foundation

enum LuskoDiskUsageTests {
    static func run(_ suite: TestSuite) {
        suite.expect(LuskoDU.sizeOnDisk(length: 536_870_912_000, blocks: 32) == 16_384, "disk usage: a sparse file counts its blocks")
        suite.expect(LuskoDU.sizeOnDisk(length: 10, blocks: 8) == 10, "disk usage: a small file counts its length")
        suite.run("LuskoDiskUsageTests.testScanTotalsMatchTheTree") { totals(suite) }
        suite.run("LuskoDiskUsageTests.testSymlinksAreNeverFollowedOrCounted") { symlinks(suite) }
        suite.run("LuskoDiskUsageTests.testHardLinksCountPerPathAndSparseFilesByDiskSpace") { hardLinksAndSparse(suite) }
        suite.run("LuskoDiskUsageTests.testPermissionDeniedFolderIsSkippedAndNamed") { permissionDenied(suite) }
        suite.run("LuskoDiskUsageTests.testDeepFoldersRollUpIntoTheDepthLimit") { depthRollUp(suite) }
        suite.run("LuskoDiskUsageTests.testProtectedFoldersAreNotOpenedUnlessScannedDirectly") { protectedFolders(suite) }
        suite.run("LuskoDiskUsageTests.testCancelStopsTheWalk") { cancelWalk(suite) }
        suite.run("LuskoDiskUsageTests.testEntryLimitTruncates") { entryLimit(suite) }
        suite.run("LuskoDiskUsageTests.testProgressSnapshotsGrowAndAreDetached") { progress(suite) }
        suite.run("LuskoDiskUsageTests.testTopFilesAreBoundedAndOrdered") { topFiles(suite) }
        suite.run("LuskoDiskUsageTests.testPruneKeepsAConnectedTree") { prune(suite) }
        suite.run("LuskoDiskUsageTests.testSmallItemsGroupIntoOther") { otherGroup(suite) }
        suite.run("LuskoDiskUsageTests.testTableSortAndExpand") { table(suite) }
        suite.run("LuskoDiskUsageTests.testColumnsAndHistory") { columnsAndHistory(suite) }
        suite.run("LuskoDiskUsageTests.testRemoveFromResultPatchesAncestors") { removal(suite) }
        suite.run("LuskoDiskUsageTests.testRingAndTreemapGeometry") { geometry(suite) }
        suite.run("LuskoDiskUsageTests.testStatusLines") { status(suite) }
        suite.run("LuskoDiskUsageTests.testTrashGuards") { trashGuards(suite) }
        suite.run("LuskoDiskUsageTests.testTrashMovesToTheTrashNeverDeletes") { trashMoves(suite) }
    }

    // MARK: Helpers

    private static func makeRoot(_ name: String) -> String {
        let base = NSTemporaryDirectory() + "lusko-du-\(name)-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: base, withIntermediateDirectories: true)
        return URL(fileURLWithPath: base).resolvingSymlinksInPath().path
    }

    private static func write(_ root: String, _ rel: String, bytes: Int) {
        let path = root + "/" + rel
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: path, contents: Data(count: bytes))
    }

    private static func scan(_ root: String, _ options: LuskoDUScanOptions = LuskoDUScanOptions(),
                             cancel: LuskoDUCancel = LuskoDUCancel(),
                             progress: ((LuskoDUProgress) -> Void)? = nil) -> LuskoDUResult {
        var options = options
        options.home = "/nonexistent-home"
        return LuskoDUScanner(root: root, options: options, cancel: cancel, onProgress: progress).run()
    }

    // MARK: Scanner

    private static func totals(_ suite: TestSuite) {
        let root = makeRoot("totals")
        defer { try? FileManager.default.removeItem(atPath: root) }
        write(root, "a/b/large", bytes: 1_048_576)
        write(root, "top", bytes: 524_288)
        let r = scan(root)
        suite.expect(r.tree.bytes == 1_572_864, "root bytes: got \(r.tree.bytes)")
        suite.expect(r.tree.files == 2 && r.tree.dirs == 2, "root counts files/dirs: \(r.tree.files)/\(r.tree.dirs)")
        suite.expect(r.tree.children.map(\.rel) == ["a"] && r.tree.children[0].bytes == 1_048_576, "child a holds the large file")
        suite.expect(LuskoDU.findNode(r.tree, "a/b")?.bytes == 1_048_576, "a/b holds it too")
        suite.expect(r.topFiles.map(\.rel) == ["a/b/large", "top"], "largest files in order: \(r.topFiles.map(\.rel))")
        suite.expect(!r.truncated && r.stopReason == nil && r.unreadableCount == 0, "a complete, clean scan")

        // The same number `du -sA` reports.
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/du")
        p.arguments = ["-sA", root]
        p.environment = ["BLOCKSIZE": "512"]
        let pipe = Pipe()
        p.standardOutput = pipe
        try? p.run()
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        p.waitUntilExit()
        let blocks = Int64(out.split(whereSeparator: { $0 == "\t" || $0 == " " }).first ?? "") ?? -1
        suite.expect(blocks > 0 && abs(blocks * 512 - r.tree.bytes) * 100 < r.tree.bytes, "within 1% of du -sA (\(blocks * 512))")
    }

    private static func symlinks(_ suite: TestSuite) {
        let root = makeRoot("links")
        let outside = makeRoot("outside")
        defer { try? FileManager.default.removeItem(atPath: root); try? FileManager.default.removeItem(atPath: outside) }
        write(root, "real/file", bytes: 1000)
        write(outside, "big/huge", bytes: 5_000_000)
        symlink(outside + "/big", root + "/escape")  // a folder link out of the tree
        symlink(root + "/real/file", root + "/filelink")  // a file link inside it
        symlink(root, root + "/real/loop")  // a loop back to the root
        let r = scan(root)
        suite.expect(r.tree.bytes == 1000 && r.tree.files == 1, "only the real file counts: \(r.tree.bytes) bytes, \(r.tree.files) files")
        suite.expect(r.tree.dirs == 1, "only the real folder counts: \(r.tree.dirs)")
        suite.expect(LuskoDU.findNode(r.tree, "escape") == nil, "the link out of the tree is not a node")
        // A scan of a symlinked ROOT resolves the picked root only.
        symlink(root, outside + "/rootlink")
        suite.expect(scan(outside + "/rootlink").tree.bytes == 1000, "a symlinked root resolves to its folder")
    }

    private static func hardLinksAndSparse(_ suite: TestSuite) {
        let root = makeRoot("links2")
        defer { try? FileManager.default.removeItem(atPath: root) }
        write(root, "one", bytes: 100)
        link(root + "/one", root + "/two")  // same inode, two paths
        let sparse = root + "/sparse"
        let fd = open(sparse, O_CREAT | O_WRONLY, 0o644)
        ftruncate(fd, 1_048_576)  // nothing allocated, apparent size 1 MiB
        close(fd)
        let r = scan(root)
        suite.expect(r.tree.files == 3, "three paths: \(r.tree.files)")
        suite.expect(r.tree.bytes == 200, "a hard link counts once per path, a sparse file only what it takes on disk: \(r.tree.bytes)")
    }

    private static func permissionDenied(_ suite: TestSuite) {
        let root = makeRoot("denied")
        defer {
            chmod(root + "/locked", 0o755)
            try? FileManager.default.removeItem(atPath: root)
        }
        write(root, "ok/file", bytes: 300)
        write(root, "locked/secret", bytes: 9999)
        chmod(root + "/locked", 0o000)
        let r = scan(root)
        suite.expect(r.tree.bytes == 300, "the readable part is counted, the locked folder is not: \(r.tree.bytes)")
        suite.expect(r.unreadableCount == 1 && r.unreadable == ["locked"], "the locked folder is named: \(r.unreadable)")
        suite.expect(!r.truncated, "a denied folder does not stop the scan")
        let line = LuskoDUStatus.line(running: false, hasResult: true, truncated: false, stopReason: nil, error: nil, progress: nil,
                                      notOpened: [], unreadableCount: r.unreadableCount)
        suite.expect(line == "Complete (1 folder could not be read)", "status says so: \(line)")
    }

    private static func depthRollUp(_ suite: TestSuite) {
        let root = makeRoot("deep")
        defer { try? FileManager.default.removeItem(atPath: root) }
        let path = (1...11).map { "d\($0)" }.joined(separator: "/")
        write(root, path + "/leaf", bytes: 700)
        let r = scan(root)
        let d8 = (1...8).map { "d\($0)" }.joined(separator: "/")
        suite.expect(r.tree.bytes == 700 && r.tree.files == 1 && r.tree.dirs == 11, "root: \(r.tree.bytes)/\(r.tree.files)/\(r.tree.dirs)")
        suite.expect(LuskoDU.findNode(r.tree, d8)?.bytes == 700, "the depth-8 folder holds the rolled-up bytes")
        suite.expect(LuskoDU.findNode(r.tree, d8 + "/d9") == nil, "nothing deeper has a node of its own")
        suite.expect(r.topFiles.map(\.rel) == [path + "/leaf"], "the file is still listed with its full path")
    }

    private static func protectedFolders(_ suite: TestSuite) {
        let home = makeRoot("home")
        defer { try? FileManager.default.removeItem(atPath: home) }
        write(home, "Desktop/pic", bytes: 4000)
        write(home, "Documents/doc", bytes: 5000)
        write(home, "Library/Mobile Documents/x", bytes: 600)
        write(home, "Pictures/Old.photoslibrary/blob", bytes: 7000)
        write(home, "Projects/code", bytes: 100)
        var options = LuskoDUScanOptions()
        options.home = home
        let r = LuskoDUScanner(root: home, options: options).run()
        suite.expect(r.tree.bytes == 100, "protected folders are left out: \(r.tree.bytes)")
        suite.expect(Set(r.notOpened) == ["Desktop", "Documents", "Library/Mobile Documents", "Pictures/Old.photoslibrary"],
                     "and named: \(r.notOpened)")
        let line = LuskoDUStatus.notOpenedLine(r.notOpened.sorted())
        suite.expect(line == "Desktop, Documents, iCloud Drive, Old.photoslibrary not included — open them first",
                     "the line reads like Nolvi's: \(line ?? "nil")")
        let direct = LuskoDUScanner(root: home + "/Desktop", options: options).run()
        suite.expect(direct.tree.bytes == 4000 && direct.notOpened.isEmpty, "scanned directly, a protected folder is included")
    }

    private static func cancelWalk(_ suite: TestSuite) {
        let root = makeRoot("cancel")
        defer { try? FileManager.default.removeItem(atPath: root) }
        for i in 0..<60 { write(root, "dir\(i)/f", bytes: 10) }
        let pre = LuskoDUCancel()
        pre.cancel()
        let early = scan(root, cancel: pre)
        suite.expect(early.truncated && early.stopReason == "cancelled" && early.tree.files == 0, "cancelled before it starts: \(early.tree.files) files")

        let flag = LuskoDUCancel()
        var options = LuskoDUScanOptions()
        options.progressInterval = 0
        let mid = scan(root, options, cancel: flag) { _ in flag.cancel() }
        suite.expect(mid.truncated && mid.stopReason == "cancelled", "cancelled mid-walk is marked stopped")
        suite.expect(mid.tree.files < 60, "and it stopped early: \(mid.tree.files) of 60 files")
        let line = LuskoDUStatus.line(running: false, hasResult: true, truncated: true, stopReason: "cancelled", error: nil, progress: nil,
                                      notOpened: [], unreadableCount: 0)
        suite.expect(line == "Stopped (cancelled) — incomplete", line)
    }

    private static func entryLimit(_ suite: TestSuite) {
        let root = makeRoot("limit")
        defer { try? FileManager.default.removeItem(atPath: root) }
        for i in 0..<30 { write(root, "f\(i)", bytes: 1) }
        var options = LuskoDUScanOptions()
        options.maxEntries = 10
        let r = scan(root, options)
        suite.expect(r.truncated && r.stopReason == "limit-or-deadline", "the entry limit stops the scan")
        suite.expect(r.tree.files == 10, "after exactly the limit: \(r.tree.files)")
    }

    private static func progress(_ suite: TestSuite) {
        let root = makeRoot("progress")
        defer { try? FileManager.default.removeItem(atPath: root) }
        for i in 0..<20 { write(root, "d\(i)/sub/f", bytes: 100) }
        var options = LuskoDUScanOptions()
        options.progressInterval = 0
        var seen: [LuskoDUProgress] = []
        let final = scan(root, options) { seen.append($0) }
        suite.expect(seen.count >= 2, "progress is reported while it walks: \(seen.count) reports")
        suite.expect(zip(seen, seen.dropFirst()).allSatisfy { $0.bytes <= $1.bytes }, "totals only grow")
        // the first report, not the last: on a loaded host the throttle can let the final report land after the last file (12-12)
        suite.expect(seen.first.map { $0.bytes < final.tree.bytes } ?? false, "and reports come before the end")
        let first = seen[0]
        let before = first.tree.bytes
        final.tree.bytes = 0  // editing the final tree must not touch a report
        suite.expect(first.tree.bytes == before && first.tree !== final.tree, "a report is a detached copy")
    }

    private static func topFiles(_ suite: TestSuite) {
        let root = makeRoot("top")
        defer { try? FileManager.default.removeItem(atPath: root) }
        for i in 1...10 { write(root, "f\(i)", bytes: i * 10) }
        write(root, "a-tie", bytes: 90)
        var options = LuskoDUScanOptions()
        options.topFiles = 3
        let r = scan(root, options)
        suite.expect(r.topFiles.map(\.rel) == ["f10", "a-tie", "f9"] && r.topFiles.map(\.size) == [100, 90, 90],
                     "the three largest, ties by name: \(r.topFiles.map(\.rel))")
        suite.expect(r.tree.files == 11, "every file is still counted")
    }

    // MARK: Model

    private static func node(_ rel: String, _ bytes: Int64, _ files: Int, dirs: Int = 0, _ children: [LuskoDUNode] = []) -> LuskoDUNode {
        let n = LuskoDUNode(rel: rel)
        n.bytes = bytes; n.files = files; n.dirs = dirs; n.children = children
        return n
    }

    /// Nolvi's `result()` fixture: two big folders, one big own file and 40 tiny own files.
    private static func fixture() -> LuskoDUResult {
        let big = node("big", 6000, 3, dirs: 1, [node("big/inner", 5000, 1)])
        let root = node("", 10_400, 45, dirs: 3, [big, node("mid", 3000, 1)])
        var files = [LuskoDUFile(rel: "big/inner/huge.bin", size: 5000, mtime: nil), LuskoDUFile(rel: "big/a.bin", size: 600, mtime: nil),
                     LuskoDUFile(rel: "mid/m.bin", size: 3000, mtime: nil), LuskoDUFile(rel: "own.iso", size: 1000, mtime: nil)]
        for i in 0..<40 { files.append(LuskoDUFile(rel: String(format: "t%02d.txt", i), size: 10, mtime: nil)) }
        return LuskoDUResult(tree: root, topFiles: files, truncated: false, stopReason: nil, notOpened: [], unreadable: [], unreadableCount: 0)
    }

    private static func prune(_ suite: TestSuite) {
        let r = fixture()
        let all = [r.tree, r.tree.children[0], r.tree.children[0].children[0], r.tree.children[1]]
        let pruned = LuskoDU.pruneNodes(all, maxNodes: 3)
        suite.expect(pruned.rel == "" && pruned.bytes == 10_400, "rooted at the whole")
        suite.expect(pruned.children.map(\.rel) == ["big"] && pruned.children[0].children.map(\.rel) == ["big/inner"],
                     "the 3 largest nodes (root, big, big/inner) as one connected tree")
        suite.expect(pruned.children[0] !== r.tree.children[0], "and detached from the originals")
    }

    private static func otherGroup(_ suite: TestSuite) {
        let r = fixture()
        let items = LuskoDU.displayItems(r.tree, topFiles: r.topFiles)
        suite.expect(items.map(\.kind) == [.dir, .dir, .file, .other], "kinds: \(items.map(\.kind))")
        let other = items[3]
        suite.expect(other.name == "Other (40 small items)" && other.bytes == 400 && other.members.count == 40, "the Other group: \(other.name)")
        suite.expect(LuskoDU.displayItems(r.tree, topFiles: r.topFiles, expandOther: true).count == 43, "expanding lists all 43")
        let few = LuskoDU.displayItems(node("", 1000, 2), topFiles: [LuskoDUFile(rel: "a", size: 995, mtime: nil), LuskoDUFile(rel: "b", size: 5, mtime: nil)])
        suite.expect(few.map(\.name) == ["a", "b"], "a group of one is not a group")
        let many = (0..<300).map { LuskoDUFile(rel: String(format: "p%03d.jpg", $0), size: 100, mtime: nil) }
        let photos = LuskoDU.displayItems(node("", 30_000, 300), topFiles: many)
        suite.expect(photos.count == 33 && photos[32].kind == .other && photos[32].name == "Other (268 small items)" && photos[32].bytes == 26_800,
                     "300 equal photos keep 32 and group 268: \(photos.count)")
    }

    private static func table(_ suite: TestSuite) {
        let r = fixture()
        func rels(_ rows: [LuskoDURow]) -> [String] { rows.map(\.item.rel) }
        suite.expect(Array(rels(LuskoDU.tableRows(tree: r.tree, topFiles: r.topFiles, rel: "", expanded: [])).prefix(3)) == ["big", "mid", "own.iso"], "default: size descending")
        suite.expect(Array(rels(LuskoDU.tableRows(tree: r.tree, topFiles: r.topFiles, rel: "", expanded: [], sort: LuskoDUSort(key: .name, ascending: true))).prefix(2)) == ["big", "mid"], "by name")
        suite.expect(rels(LuskoDU.tableRows(tree: r.tree, topFiles: r.topFiles, rel: "", expanded: [], sort: LuskoDUSort(key: .size, ascending: true))).first == "\u{0}other", "size ascending starts with Other")
        let open = LuskoDU.tableRows(tree: r.tree, topFiles: r.topFiles, rel: "", expanded: ["big", "\u{0}other"])
        suite.expect(Array(rels(open).prefix(4)) == ["big", "big/inner", "big/a.bin", "big\u{0}rest"], "expanding big lists its items: \(rels(open).prefix(4))")
        suite.expect(open[1].depth == 1, "one level deeper")
        suite.expect(open.filter { $0.depth == 1 && $0.item.kind == .file && $0.item.rel.hasPrefix("t") }.count == 40, "Other lists its 40 members")
        let byFiles = LuskoDU.sortItems([LuskoDUItem(kind: .file, rel: "b", name: "b", bytes: 1, files: 9, node: nil),
                                         LuskoDUItem(kind: .file, rel: "a", name: "a", bytes: 2, files: 1, node: nil)],
                                        LuskoDUSort(key: .files, ascending: false))
        suite.expect(byFiles[0].name == "b", "by file count")
    }

    private static func columnsAndHistory(_ suite: TestSuite) {
        let r = fixture()
        let cols = LuskoDU.columns(tree: r.tree, topFiles: r.topFiles, rel: "", path: ["big", "big/inner"])
        suite.expect(cols.count == 3, "three columns: \(cols.count)")
        suite.expect(cols[1].items.map(\.rel) == ["big/inner", "big/a.bin", "big\u{0}rest"], "second column: \(cols[1].items.map(\.rel))")
        suite.expect(cols[2].items.map(\.rel) == ["big/inner/huge.bin"], "third column: \(cols[2].items.map(\.rel))")
        var h = LuskoDUHistory()
        h.go("big"); h.go("big/inner")
        suite.expect(h.back() == "big" && h.canForward, "back, and forward is possible")
        h.go("mid")
        suite.expect(!h.canForward && h.current == "mid", "a new step drops the forward list")
        suite.expect(!h.go("mid"), "going where you already are is no step")
        suite.expect(LuskoDU.parentOf("a/b/c") == "a/b" && LuskoDU.parentOf("a") == "" && LuskoDU.baseName("a/b/c") == "c", "path helpers")
    }

    private static func removal(_ suite: TestSuite) {
        var r = fixture()
        suite.expect(LuskoDU.removeFromResult(&r, rel: "big/inner", isDir: true), "a folder is removed")
        suite.expect(r.tree.bytes == 5400, "the root loses it: \(r.tree.bytes)")
        suite.expect(r.tree.children[0].bytes == 1000 && r.tree.children[0].children.isEmpty, "its parent loses it and the node")
        suite.expect(!r.topFiles.contains { $0.rel.hasPrefix("big/inner/") }, "files under it leave the list")
        suite.expect(LuskoDU.removeFromResult(&r, rel: "own.iso", isDir: false), "a file is removed")
        suite.expect(r.tree.bytes == 4400 && r.tree.files == 43, "totals: \(r.tree.bytes)/\(r.tree.files)")
        suite.expect(!LuskoDU.removeFromResult(&r, rel: "nope", isDir: true), "an unknown path is a no-op")
        suite.expect(!LuskoDU.removeFromResult(&r, rel: "", isDir: true), "the root cannot be removed")
    }

    private static func geometry(_ suite: TestSuite) {
        let tree = node("", 100, 2, dirs: 2, [node("<a>", 60, 1), node("b", 40, 1)])
        let arcs = LuskoDULayout.arcs(tree: tree, radius: 100, topFiles: [])
        suite.expect(arcs.count == 3, "root plus two slices: \(arcs.count)")
        suite.expectClose(arcs[1].end - arcs[1].start, Double.pi * 2 * 0.6, "the 60% slice spans 60% of the circle", tol: 1e-9)
        suite.expect(LuskoDULayout.hitArc(arcs, x: 175, y: 100, width: 200, height: 200)?.item.rel == "<a>", "a click at 3 o'clock hits <a>")
        suite.expect(LuskoDULayout.hitArc(arcs, x: 100, y: 100, width: 200, height: 200)?.item.rel == "", "the centre is the root")

        let rects = LuskoDULayout.rectangles(tree: tree, width: 400, height: 300, topFiles: [])
        suite.expect(rects.count == 3, "root plus two rectangles")
        suite.expectClose(rects[1].w * rects[1].h, 72_000, "the 60% area", tol: 1e-6)
        suite.expectClose(rects[2].w * rects[2].h, 48_000, "the 40% area", tol: 1e-6)
        suite.expect(LuskoDULayout.hitRect(rects, x: rects[1].x + 1, y: rects[1].y + 1)?.item.rel == "<a>", "hit testing finds the deepest rectangle")

        let r = fixture()
        let ring = LuskoDULayout.arcs(tree: r.tree, radius: 200, topFiles: r.topFiles)
        let top = ring.filter { $0.level == 1 }
        suite.expect(top.map(\.item.name) == ["big", "mid", "own.iso", "Other (40 small items)"], "Other is ONE slice: \(top.map(\.item.name))")
        let names = LuskoDULayout.labelled(ring).map(\.item.name)
        suite.expect(names.contains("big") && names.contains("mid") && !names.contains("Other (40 small items)"), "only large slices are labelled: \(names)")
        let open = LuskoDULayout.arcs(tree: r.tree, radius: 200, topFiles: r.topFiles, expandOther: ["\u{0}other"])
        suite.expect(open.filter { $0.level == 1 }.count == 43, "expanding Other draws every item")
    }

    private static func status(_ suite: TestSuite) {
        func line(_ notOpened: [String]) -> String {
            LuskoDUStatus.line(running: false, hasResult: true, truncated: false, stopReason: nil, error: nil, progress: nil, notOpened: notOpened, unreadableCount: 0)
        }
        suite.expect(line(["Desktop", "Documents", "Downloads"]) == "Complete (Desktop, Documents, Downloads not included — open them first)", "three folders")
        suite.expect(line(["Library/Mobile Documents"]) == "Complete (iCloud Drive not included — open it first)", "iCloud Drive")
        suite.expect(line([]) == "Complete", "nothing left out")
        let running = LuskoDUStatus.line(running: true, hasResult: false, truncated: false, stopReason: nil, error: nil,
                                         progress: (files: 1234, dirs: 56, bytes: 2_000_000), notOpened: [], unreadableCount: 0)
        suite.expect(running == "Scanning… 1,234 files in 56 folders, 2 MB so far", running)
    }

    // MARK: Trash

    private static func trashGuards(_ suite: TestSuite) {
        let root = makeRoot("guard")
        let outside = makeRoot("guard-outside")
        defer { try? FileManager.default.removeItem(atPath: root); try? FileManager.default.removeItem(atPath: outside) }
        write(root, "keep/file", bytes: 10)
        write(outside, "victim", bytes: 10)
        symlink(outside, root + "/link")
        func refused(_ rel: String, confirmed: Bool = true) -> LuskoDUTrash.Refusal? {
            if case .failure(let r) = LuskoDUTrash.moveToTrash(rel: rel, root: root, confirmed: confirmed) { return r }
            return nil
        }
        suite.expect(refused("keep/file", confirmed: false) == .notConfirmed, "an unconfirmed Trash is refused")
        suite.expect(FileManager.default.fileExists(atPath: root + "/keep/file"), "and nothing moved")
        suite.expect(refused("") == .isRoot, "the scanned folder itself is refused")
        suite.expect(refused("../x") == .notAnItem && refused("keep/../../x") == .notAnItem && refused("/etc/hosts") == .notAnItem, "no `..` and no absolute paths")
        suite.expect(refused("keep\u{0}other") == .notAnItem, "groups are not items")
        suite.expect(refused("link/victim") == .outsideRoot, "a folder swapped for a symlink out of the tree is refused")
        suite.expect(FileManager.default.fileExists(atPath: outside + "/victim"), "and the file outside is untouched")
        suite.expect(refused("keep/gone") == .missing, "an item that is already gone")
    }

    private static func trashMoves(_ suite: TestSuite) {
        let root = makeRoot("trash")
        defer { try? FileManager.default.removeItem(atPath: root) }
        write(root, "sub/doomed.bin", bytes: 64)
        write(root, "sub/stays", bytes: 8)
        switch LuskoDUTrash.moveToTrash(rel: "sub/doomed.bin", root: root, confirmed: true) {
        case .success(let landed):
            suite.expect(!FileManager.default.fileExists(atPath: root + "/sub/doomed.bin"), "the file left the folder")
            suite.expect(landed.map { FileManager.default.fileExists(atPath: $0.path) } == true, "and it is in the Trash, not deleted: \(landed?.path ?? "nil")")
            if let landed { try? FileManager.default.removeItem(at: landed) }  // our own test file
        case .failure(let refusal):
            suite.expect(false, "Trash failed: \(refusal)")
        }
        suite.expect(FileManager.default.fileExists(atPath: root + "/sub/stays"), "a sibling is untouched")
    }
}
