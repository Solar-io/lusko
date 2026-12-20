// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H M2. See MEGASdk+LuskoWebDav.h. Compiled with the SDK bindings (ARC, C++17, ENABLE_CHAT,
// HAVE_LIBUV) by Tools/build-mega-sdk-macos.sh, so the MegaApi vtable matches libSDKlib.a.
//
// The binding keeps the C++ MegaApi in a private `megaApi` property (declared inside MEGASdk.mm,
// so not visible here). It is read with objc_msgSend, as the M0 spike shim did.

#import "MEGASdk+LuskoWebDav.h"
#import <objc/message.h>
#import <objc/runtime.h>
#include <cstdlib>
#include "megaapi.h"

using namespace mega;

@implementation MEGASdk (LuskoWebDav)

- (nullable NSString *)luskoWebDavRootLink {
    MegaApi *api = ((MegaApi * (*)(id, SEL))objc_msgSend)(self, sel_registerName("megaApi"));
    if (api == nullptr) return nil;
    // getRootNode returns a node the caller owns.
    MegaNode *root = api->getRootNode();
    if (root == nullptr) return nil;
    char *link = api->httpServerGetLocalWebDavLink(root);
    delete root;
    if (link == nullptr) return nil;
    NSString *result = [NSString stringWithUTF8String:link];
    delete[] link;
    return result;
}

@end
