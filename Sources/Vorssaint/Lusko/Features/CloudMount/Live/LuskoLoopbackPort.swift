// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H, slices H3 and H4. Whether a loopback TCP port can be bound right now. APP-ONLY.
// One probe for both users: H4's OAuth port check (rclone's fixed redirect port) and H3's
// stale-mount recovery (the port a dead NFS server was recorded on, §6.4.3).

import Darwin
import Foundation

enum LuskoLoopbackPort {
    /// Binds `127.0.0.1:<port>` and closes again. `SO_REUSEADDR` is set the way Go's
    /// listener sets it, so a socket in TIME_WAIT does not read as busy while a
    /// listener (any app, including a stale rclone) does.
    static func isFree(_ port: UInt16) -> Bool {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        var on: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let status = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return status == 0
    }
}
