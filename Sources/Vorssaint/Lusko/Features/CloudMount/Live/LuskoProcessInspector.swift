// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H, slice H2. Reads the FACTS the orphan rule looks at for one pid: uid,
// exact argv and resolved executable path (docs/lusko/WPH-CLOUD-MOUNT.md §5, §6.4.4).
// APP-ONLY. The decision is `LuskoRcloneSupervisorPolicy.decideOrphan`.
//
// argv comes from `sysctl KERN_PROCARGS2`, not from `ps`: `ps` flattens argv into
// one string, and `Application Support` has a space in it, so the element boundaries
// the rule matches on ("our exact socket, as one whole element") would be lost.
//
// Read only. Nothing here sends a signal.

import Foundation
import Darwin

enum LuskoProcessInspector {
    /// nil when the process is gone, is a zombie, or cannot be inspected.
    static func facts(pid: Int32) -> LuskoRcloneSupervisorPolicy.ProcessFacts? {
        guard pid > 1 else { return nil }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        guard info.pbi_status != UInt32(SZOMB) else { return nil }
        guard let path = executablePath(pid: pid), let argv = arguments(pid: pid) else { return nil }
        return .init(pid: pid, uid: info.pbi_uid, argv: argv, executablePath: path)
    }

    static func isAlive(pid: Int32) -> Bool {
        facts(pid: pid) != nil
    }

    static func executablePath(pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let n = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard n > 0 else { return nil }
        return String(cString: buffer)
    }

    /// `realpath(3)`. The kernel reports the resolved path (`/private/tmp/…`), so the
    /// helper path we compare it with has to be resolved the same way.
    static func resolved(_ path: String) -> String {
        guard let real = realpath(path, nil) else { return path }
        defer { free(real) }
        return String(cString: real)
    }

    static func arguments(pid: Int32) -> [String]? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var length = 0
        guard sysctl(&mib, 3, nil, &length, nil, 0) == 0, length > MemoryLayout<Int32>.size else { return nil }
        var buffer = [UInt8](repeating: 0, count: length)
        guard sysctl(&mib, 3, &buffer, &length, nil, 0) == 0 else { return nil }
        buffer = Array(buffer.prefix(length))
        let argc = buffer.withUnsafeBytes { $0.load(as: Int32.self) }
        var index = MemoryLayout<Int32>.size
        // Skip the executable path, then the NUL padding that follows it.
        while index < buffer.count, buffer[index] != 0 { index += 1 }
        while index < buffer.count, buffer[index] == 0 { index += 1 }
        var out: [String] = []
        while out.count < Int(argc), index < buffer.count {
            var end = index
            while end < buffer.count, buffer[end] != 0 { end += 1 }
            out.append(String(decoding: buffer[index..<end], as: UTF8.self))
            index = end + 1
        }
        return out.count == Int(argc) ? out : nil
    }

    /// Mount points currently in the kernel mount table (`getfsstat`). Never `stat`s
    /// a mount point, which can block on a dead NFS server.
    static func mountTable() -> [String] {
        let count = getfsstat(nil, 0, MNT_NOWAIT)
        guard count > 0 else { return [] }
        var entries = [Darwin.statfs](repeating: Darwin.statfs(), count: Int(count))
        let bytes = Int32(MemoryLayout<Darwin.statfs>.size * Int(count))
        let got = getfsstat(&entries, bytes, MNT_NOWAIT)
        guard got > 0 else { return [] }
        return entries.prefix(Int(got)).map { entry in
            var name = entry.f_mntonname
            return withUnsafePointer(to: &name) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
            }
        }
    }
}
