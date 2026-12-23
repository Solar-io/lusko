// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Apple Shortcuts in the Command Bar. The listing and the run go against a stub script standing in for
// `/usr/bin/shortcuts`; the person's own shortcuts are never listed or run.

import Foundation

enum LuskoAppleShortcutsTests {
    private static let first = "11111111-2222-3333-4444-555555555555"
    private static let second = "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"
    private static let failing = "99999999-9999-9999-9999-999999999999"
    private static let cancelling = "77777777-7777-7777-7777-777777777777"

    static func run(_ suite: TestSuite) {
        parsing(suite)
        sources(suite)
        stubbed(suite)
        index(suite)
    }

    private static func parsing(_ suite: TestSuite) {
        let parsed = LuskoAppleShortcuts.parse("""
        Resize (50%) (final) (\(first))
        Resize (50%) (final) (\(second))
        Error: something (went wrong)
        No identifier here
         (\(failing))

        """)
        suite.expect(parsed == [.init(id: first, name: "Resize (50%) (final)"),
                                .init(id: second, name: "Resize (50%) (final)")],
                     "shortcuts: parentheses stay in the name, twins keep their own ids, junk is skipped")
        suite.expect(parsed.first?.rowID == "shortcut.\(first)", "shortcuts: the row is filed by identifier")
        suite.expect(LuskoAppleShortcuts.parse("Two\u{2028}lines (\(first))\n")
                        == [.init(id: first, name: "Two\u{2028}lines")],
                     "shortcuts: a name holding a Unicode line separator stays whole")
        suite.expect(LuskoAppleShortcuts.parse("").isEmpty, "shortcuts: a Mac with none lists none")
    }

    private static func sources(_ suite: TestSuite) {
        let rowID = "shortcut.\(first)"
        suite.expect(CommandBarPreferences.source(ofRowID: rowID) == .shortcuts
                        && CommandBarPreferences.acceptsAlias(rowID: rowID),
                     "shortcuts: rows have their own source and can be given a name")
        suite.expect(!CommandBarPreferences.isEnabled(.shortcuts, disabledRaw: "shortcuts"),
                     "shortcuts: the source can be switched off")
        suite.expect(CommandBarPreferences.sourcePriority(from: "files,apps").contains(.shortcuts),
                     "shortcuts: a saved order from an older build still ranks them")
        for language in AppLanguage.allCases {
            let strings = LuskoAppleShortcutsStrings.current(language)
            suite.expect(!strings.kind.isEmpty && !strings.category.isEmpty
                            && String(format: strings.failedFormat, "Zed").contains("Zed"),
                         "shortcuts: \(language.rawValue) has a label and names the one that failed")
        }
    }

    private static func stubbed(_ suite: TestSuite) {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("lusko-shortcuts-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let stub = folder.appendingPathComponent("shortcuts").path
        let log = folder.appendingPathComponent("ran.txt").path
        let release = folder.appendingPathComponent("release").path
        let script = """
        #!/bin/sh
        if [ "$1" = list ]; then
          [ "$2" = --show-identifiers ] || exit 2
          echo 'Morning (work) (\(first))'
          exit 0
        fi
        if [ "$2" = \(second) ]; then
          while [ ! -e '\(release)' ]; do sleep 0.05; done
        fi
        if [ "$2" = \(failing) ]; then
          echo "Error: Couldn't find shortcut" >&2
          exit 1
        fi
        if [ "$2" = \(cancelling) ]; then
          # Far more than a pipe holds, so an undrained one would stall here.
          head -c 1048576 /dev/zero >&2
          echo 'Error: Running was cancelled' >&2
          exit 1
        fi
        echo "$@" >> '\(log)'
        """
        FileManager.default.createFile(atPath: stub, contents: Data(script.utf8),
                                       attributes: [.posixPermissions: 0o755])

        suite.expect(LuskoAppleShortcuts.list(executable: stub)
                        == [.init(id: first, name: "Morning (work)")],
                     "shortcuts: the list is asked for with identifiers and read")
        suite.expect(LuskoAppleShortcuts.list(executable: "/usr/bin/false") == nil,
                     "shortcuts: a listing that fails is not an empty list")

        var succeeded: LuskoAppleShortcuts.Outcome?
        LuskoAppleShortcuts.run(id: first, executable: stub) { succeeded = $0 }
        wait { succeeded != nil }
        suite.expect(succeeded == .succeeded, "shortcuts: a good run succeeds")
        suite.expect((try? String(contentsOfFile: log, encoding: .utf8)) == "run \(first)\n",
                     "shortcuts: the run is by identifier")

        var failed: LuskoAppleShortcuts.Outcome?
        LuskoAppleShortcuts.run(id: failing, executable: stub) { failed = $0 }
        wait { failed != nil }
        suite.expect(failed == .failed, "shortcuts: a non-zero exit is reported as a failure")

        var missing: LuskoAppleShortcuts.Outcome?
        LuskoAppleShortcuts.run(id: first, executable: folder.path + "/nope") { missing = $0 }
        wait { missing != nil }
        suite.expect(missing == .failed, "shortcuts: a command that cannot start is reported as a failure")

        var cancelled: LuskoAppleShortcuts.Outcome?
        LuskoAppleShortcuts.run(id: cancelling, executable: stub) { cancelled = $0 }
        wait { cancelled != nil }
        suite.expect(cancelled == .cancelled,
                     "shortcuts: a dismissed prompt is not a failure, however much was written first")

        // The stub holds this run open until told, as a shortcut waiting on a prompt would.
        var slow: LuskoAppleShortcuts.Outcome?
        LuskoAppleShortcuts.run(id: second, executable: stub) { slow = $0 }
        suite.expect(slow == nil, "shortcuts: starting one does not wait for it")
        FileManager.default.createFile(atPath: release, contents: nil)
        wait { slow != nil }
        suite.expect(slow == .succeeded, "shortcuts: a slow one still reports when it ends")
    }

    private static func index(_ suite: TestSuite) {
        let one = [LuskoAppleShortcuts.Shortcut(id: first, name: "One")]
        let renamed = [LuskoAppleShortcuts.Shortcut(id: first, name: "Uno")]
        var answers: [[LuskoAppleShortcuts.Shortcut]?] = [one, nil, renamed]
        let lock = NSLock()
        let index = LuskoAppleShortcuts.Index(load: {
            lock.lock()
            defer { lock.unlock() }
            return answers.removeFirst()
        })

        var changes: [Bool] = []
        index.reload { changes.append($0) }
        index.reload { changes.append($0) }
        suite.expect(index.shortcuts.isEmpty, "shortcuts: asking for the list never waits for it")
        wait { changes.count == 2 }
        suite.expect(changes == [true, true] && index.shortcuts == one,
                     "shortcuts: callers during one listing share its answer")
        index.reload { changes.append($0) }
        wait { changes.count == 3 }
        suite.expect(changes.last == false && index.shortcuts == one,
                     "shortcuts: a failed listing keeps the last list")
        index.reload { changes.append($0) }
        wait { changes.count == 4 }
        suite.expect(changes.last == true && index.shortcuts == renamed
                        && index.shortcuts.first?.rowID == one.first?.rowID,
                     "shortcuts: a rename shows up and keeps the same row id")
        index.clear()
        suite.expect(index.shortcuts.isEmpty, "shortcuts: clearing drops the list")
    }

    /// Spins the main run loop, where the answers land. Generous: a loaded Mac starts processes slowly.
    private static func wait(_ done: () -> Bool) {
        let deadline = Date().addingTimeInterval(30)
        while !done(), Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
    }
}
