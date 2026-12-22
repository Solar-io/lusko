// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko

import Foundation

/// The Trash leftovers review removes data only after the person confirms it, and
/// only while the app is still the copy that was moved. Runs as
/// `./build.sh --test-suite=lusko-trash-cleanup`.
enum LuskoTrashCleanupTests {
    static func run(_ suite: TestSuite) {
        suite.run("LuskoTrashCleanup.nothingRemovedWithoutConfirmation") { noRemovalWithoutConfirmation(suite) }
        suite.run("LuskoTrashCleanup.staleMoveOrOtherBundleStopsRemoval") { staleMoveStops(suite) }
        suite.run("LuskoTrashCleanup.bundleIDAndIdentityReadTheSamePlist") { samePlist(suite) }
    }

    /// The bundle ID a selection verifies and the Info.plist its identity is
    /// recorded from must be one file. A wrapper (an iPhone or iPad app on a Mac)
    /// has an outer Contents/Info.plist beside its WrappedBundle link, and a
    /// divergence there would check one app while offering another's leftovers.
    private static func samePlist(_ suite: TestSuite) {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("lusko-trash-plist-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        func writePlist(_ id: String, to url: URL) {
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try? PropertyListSerialization.data(
                fromPropertyList: ["CFBundleIdentifier": id, "CFBundleExecutable": "x", "CFBundlePackageType": "APPL"],
                format: .xml, options: 0)
            try? data?.write(to: url)
        }
        func plistID(_ url: URL) -> String? {
            guard let data = try? Data(contentsOf: url),
                  let dict = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
            else { return nil }
            return dict["CFBundleIdentifier"] as? String
        }

        // A wrapper whose outer Contents names another app than the wrapped one.
        let wrapper = root.appendingPathComponent("Wrapper.app", isDirectory: true)
        writePlist("com.outer.contents", to: wrapper.appendingPathComponent("Contents/Info.plist"))
        writePlist("com.inner.wrapped", to: wrapper.appendingPathComponent("Wrapper/Inner.app/Info.plist"))
        try? fm.createSymbolicLink(atPath: wrapper.appendingPathComponent("WrappedBundle").path,
                                   withDestinationPath: "Wrapper/Inner.app")
        let wrapperInfo = UninstallerSupport.infoPlistURL(in: wrapper)
        suite.expect(UninstallerSupport.bundleIdentifier(of: wrapper) == "com.inner.wrapped",
                     "a wrapper's bundle ID comes from its wrapped Info.plist, not the outer Contents")
        suite.expect(plistID(wrapperInfo) == UninstallerSupport.bundleIdentifier(of: wrapper),
                     "the plist the identity is recorded from names the same ID the selection verifies")

        // A wrapped app whose own Contents folder holds the identifier.
        let both = root.appendingPathComponent("Both.app", isDirectory: true)
        writePlist("com.inner.contents", to: both.appendingPathComponent("Wrapper/Inner.app/Contents/Info.plist"))
        writePlist("com.inner.top", to: both.appendingPathComponent("Wrapper/Inner.app/Info.plist"))
        try? fm.createSymbolicLink(atPath: both.appendingPathComponent("WrappedBundle").path,
                                   withDestinationPath: "Wrapper/Inner.app")
        suite.expect(plistID(UninstallerSupport.infoPlistURL(in: both)) == UninstallerSupport.bundleIdentifier(of: both)
                     && UninstallerSupport.bundleIdentifier(of: both) == "com.inner.contents",
                     "a wrapped app with its own Contents reads that Contents plist for both checks")

        // A plain Mac app: no wrapper, so the outer Contents is the only plist.
        let plain = root.appendingPathComponent("Plain.app", isDirectory: true)
        writePlist("com.plain.app", to: plain.appendingPathComponent("Contents/Info.plist"))
        suite.expect(plistID(UninstallerSupport.infoPlistURL(in: plain)) == "com.plain.app"
                     && UninstallerSupport.bundleIdentifier(of: plain) == "com.plain.app",
                     "a plain Mac app verifies the ID in its own Contents/Info.plist")
    }

    private static func noRemovalWithoutConfirmation(_ suite: TestSuite) {
        suite.expect(!UninstallerSupport.trashCleanupMayRemove(confirmed: false, moveIsCurrent: true, bundleIsSelected: true),
                     "declining the alert removes nothing")
        suite.expect(UninstallerSupport.trashCleanupMayRemove(confirmed: true, moveIsCurrent: true, bundleIsSelected: true),
                     "a confirmed, current, selected move may remove")
    }

    private static func staleMoveStops(_ suite: TestSuite) {
        suite.expect(!UninstallerSupport.trashCleanupMayRemove(confirmed: true, moveIsCurrent: false, bundleIsSelected: true),
                     "a reinstalled or running app is never cleaned, even when confirmed")
        suite.expect(!UninstallerSupport.trashCleanupMayRemove(confirmed: true, moveIsCurrent: true, bundleIsSelected: false),
                     "a different bundle at the same path is never cleaned, even when confirmed")
        suite.expect(!UninstallerSupport.trashCleanupMayRemove(confirmed: false, moveIsCurrent: false, bundleIsSelected: false),
                     "no condition is met, nothing is removed")
    }
}
