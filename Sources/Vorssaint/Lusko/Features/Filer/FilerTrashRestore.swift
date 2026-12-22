// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Getting a file back out of the Trash when macOS will not let this app do it (Slice 9, acceptance 4). TEST-LINKED: Foundation.
//
// macOS guards ~/.Trash. In a macOS 26 VM, an app that moved a file there itself could move it back with an ordinary rename, but the same rename of a file that some OTHER
// program put there (Finder, a shell) failed with "Operation not permitted" and the file stayed. A user who has not given the app Full Disk Access can be in that state, so
// Undo does not depend on it: it tries the plain move first and, only when macOS answers "not permitted" for a file inside a Trash, asks Finder to make the same move. Finder
// is allowed in the Trash. That needs the person's Automation consent for Finder (a one-time macOS question, not Full Disk Access). If it is refused or cannot be had, the file
// stays in the Trash untouched and the words say where it is and how to put it back by hand.
//
// Nothing here erases: it asks Finder to MOVE one file to a folder, and it is only asked after the caller has checked that nothing is already named that in that folder.

import Darwin
import Foundation

enum FilerTrashRestore {
    /// How a restore through Finder ended. `failure` holds the plain words for the person.
    enum Result: Equatable, Sendable { case restored, failure(String) }

    /// True when `error` is macOS refusing, not the file being missing or the disk full.
    static func isPermissionRefusal(_ error: Error) -> Bool {
        let ns = error as NSError
        if ns.domain == NSPOSIXErrorDomain, ns.code == Int(EPERM) || ns.code == Int(EACCES) { return true }
        if ns.domain == NSCocoaErrorDomain, ns.code == NSFileWriteNoPermissionError || ns.code == NSFileReadNoPermissionError { return true }
        if let under = ns.userInfo[NSUnderlyingErrorKey] as? NSError, under !== ns { return isPermissionRefusal(under) }
        return false
    }

    /// The words when the file cannot be brought out. The file is still in the Trash, and the words say so.
    static func stayedWords(name: String, detail: String) -> String {
        String(format: LuskoToolWords.text("Can't put this back: macOS will not let Lusko move %@ out of the Trash%@. It is still in the Trash, untouched. In Finder, open the Trash, right-click it and choose Put Back."), "\(name)", "\(detail)")
    }

    static var notAllowedDetail: String { LuskoToolWords.text(", and Lusko is not allowed to ask Finder to do it (System Settings > Privacy & Security > Automation, then turn on Finder under Lusko)") }

    /// Asks Finder to move `from` into the folder of `to`. The caller has checked that `to` is free. Finder keeps the name, so a restore to a different name is not asked of it.
    static func finderMove(from: String, to: String) -> Result {
        let name = (from as NSString).lastPathComponent
        let folder = (to as NSString).deletingLastPathComponent
        guard (to as NSString).lastPathComponent == name else { return .failure(stayedWords(name: name, detail: "")) }
        let source = """
        tell application "Finder"
            move (POSIX file "\(escaped(from))" as alias) to (POSIX file "\(escaped(folder))" as alias)
        end tell
        """
        var error: NSDictionary?
        let run = {
            guard let script = NSAppleScript(source: source) else { return }
            _ = script.executeAndReturnError(&error)
        }
        if Thread.isMainThread { run() } else { DispatchQueue.main.sync(execute: run) }
        if let error {
            let code = (error[NSAppleScript.errorNumber] as? Int) ?? 0
            // -1743: the person (or a policy) has not allowed this app to control Finder. -600/-609: Finder is not running or not answering.
            return .failure(stayedWords(name: name, detail: code == -1743 ? notAllowedDetail : ""))
        }
        let landed = FileManager.default.fileExists(atPath: to), left = FileManager.default.fileExists(atPath: from)
        return landed && !left ? .restored : .failure(stayedWords(name: name, detail: ""))
    }

    private static func escaped(_ path: String) -> String {
        path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }
}
