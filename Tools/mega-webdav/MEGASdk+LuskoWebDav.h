// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H M2 (docs/lusko/WPH-MEGA-MOUNT.md §3.3). The two things the SDK's Objective-C binding
// does not expose for the built-in WebDAV server. Compiled into libmegabindings.a by
// Tools/build-mega-sdk-macos.sh (recipe 2) and listed in the MEGASdk module map, so Swift sees
// the category through `import MEGASdk`.

#import <Foundation/Foundation.h>
#import "MEGASdk.h"

NS_ASSUME_NONNULL_BEGIN

@interface MEGASdk (LuskoWebDav)

/// The WebDAV URL of the account's root folder, exactly as the SDK builds it. On this SDK build the
/// host is the bracketed IPv6 loopback (`[::1]`). nil when the server is not running or there is no root.
- (nullable NSString *)luskoWebDavRootLink;

@end

NS_ASSUME_NONNULL_END
