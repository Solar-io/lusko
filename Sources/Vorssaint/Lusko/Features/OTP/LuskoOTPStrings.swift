// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// One-time codes: user-visible strings. English only, like every Lusko module.
//
// Track 0 holds the hub copy. Each track adds its own strings below its marker, so three
// branches append to different places.

import Foundation

enum LuskoOTPStrings {
    static let title = "One-time codes"
    static let summary = "Keeps your two-step sign-in codes in the menu bar. Click a code to copy it. The keys stay in your login Keychain, and Touch ID or your password unlocks them."

    // MARK: Lock (Track A and B)

    /// The reason the system authentication dialog shows. It reads "Lusko wants to <reason>", so each one is a verb phrase.
    static let reasonShowCodes = "show your one-time codes"
    static let reasonTurnOffLock = "turn off the lock on your one-time codes"
    static let reasonLengthenWindow = "keep your one-time codes unlocked for longer"
    static let reasonDelete = "delete a one-time code account"
    static let reasonEdit = "change a one-time code account"
    /// Shown instead of the codes when the Mac has nothing to authenticate with.
    static let noPasscode = "Set a password or Touch ID on this Mac to use one-time codes."
    static let cannotAuthenticate = "This Mac can't confirm it's you right now, so the codes stay hidden."

    // MARK: Panel and Settings (Track B)

    // Panel: locked. A failed attempt reads `cannotAuthenticate`; a Mac with no passcode reads `noPasscode`.
    static let unlockTitle = "Unlock with Touch ID or your password"
    static let unlockPrompting = "Your codes stay hidden until you do."
    static let unlockCancelled = "Unlock was cancelled. Your codes are still hidden."
    static let unlockRelocked = "Locked again. Unlock to see your codes."
    static let unlockButton = "Unlock"
    static let unavailableTitle = "This Mac can't check it's you"
    static let unavailableSettingsHint = "Your codes stay hidden. Settings explains your options."
    static let openSettings = "Open Settings"

    // Panel: list
    static let emptyLine = "No accounts yet. Add the setup code a website shows when you turn on two-step sign-in."
    static let addAccount = "Add account"
    static let addAccountEllipsis = "Add account…"
    static let filterPlaceholder = "Filter accounts"
    static let clearFilter = "Clear filter"
    static func noMatch(_ text: String) -> String { "No account matches “\(text)”." }
    static let clickToCopy = "Click a code to copy it."
    static let copiedFooter = "Copied. The clipboard clears in 30 seconds."
    static let copied = "Copied"
    static let keyMissing = "Key missing from Keychain"
    static let keyMissingHelp = "Delete this account in Settings and add it again from the website."
    static let settingsHelp = "One-time codes settings"
    static let addHelp = "Add an account"
    static func secondsLeft(_ seconds: Int) -> String { "\(seconds) s" }
    static func secondsLeftSpoken(_ seconds: Int) -> String { seconds == 1 ? "changes in 1 second" : "changes in \(seconds) seconds" }
    static let copyHint = "Copies the code"
    static let unnamedDetail = "Its details couldn't be read."

    // Keychain errors
    static let keychainDeniedTitle = "Lusko can't read the Keychain"
    static let keychainDeniedBody = "Your accounts are still there. Allow Lusko when macOS asks, then try again."
    static func keychainErrorBody(_ status: Int32) -> String { "The Keychain answered with error \(status). Your accounts are still there." }
    static let retry = "Try Again"

    // Settings: accounts
    static let accountsHeader = "Accounts"
    static let accountsEmpty = "No accounts yet."
    static let accountsLocked = "Accounts are hidden while the codes are locked"
    static let accountsLockedDetail = "Unlock to see, edit or reorder them. Adding one doesn't need an unlock."
    static let accountsFooter = "Keys stay in your login Keychain and are never shown, here or anywhere else in Lusko."
    /// The footer once there are two or more accounts to put in order.
    static let accountsFooterReorder = "Drag to reorder. " + accountsFooter
    static let edit = "Edit"
    static let delete = "Delete"
    static let moveUp = "Move Up"
    static let moveDown = "Move Down"
    static let dragToReorder = "Drag to reorder"
    static func editLabel(_ name: String) -> String { "Edit \(name)" }
    static func deleteLabel(_ name: String) -> String { "Delete \(name)" }
    static func added(_ count: Int) -> String { count == 1 ? "Added 1 account." : "Added \(count) accounts." }
    /// After Add with the list hidden: exact copies were skipped, and only their number is given.
    static func added(_ count: Int, alreadyStored: Int) -> String {
        guard count > 0 else {
            return alreadyStored == 1 ? "Already in Lusko." : "All \(alreadyStored) were already in Lusko."
        }
        return added(count) + (alreadyStored == 1 ? " 1 was already in Lusko." : " \(alreadyStored) were already in Lusko.")
    }
    static func deleted(_ name: String) -> String { "Deleted \(name)." }
    /// A guarded change the person did not confirm with Touch ID or the password.
    static let notConfirmed = "Nothing was changed, because Lusko couldn't confirm it's you."
    static func deleteFailed(_ status: Int32?) -> String {
        guard let status else { return "Couldn't delete it from the Keychain." }
        return "Couldn't delete it from the Keychain (OSStatus \(status))."
    }
    static let orderFailed = "Couldn't save the new order."

    // Settings: lock
    static let lockHeader = "Lock"
    static let requireUnlock = "Require Touch ID or password"
    static let requireUnlockDetail = "Codes stay hidden until you unlock them."
    static let stayUnlocked = "Stay unlocked for"
    static let everyTime = "Every time"
    static func minutes(_ minutes: Int) -> String { "\(minutes) min" }
    static let lockFooter = "Lusko locks the codes again when the Mac sleeps, the screen locks, the screensaver starts or you switch users. Turning the lock off or keeping it open longer asks for Touch ID or your password first."
    static func lockUnavailable(_ reason: String) -> String { "\(reason) Until then, the lock can be turned off without checking." }

    // Settings: parameters
    static let algorithm = "Algorithm"
    static let digits = "Digits"
    static let period = "New code every"
    static func digitsValue(_ digits: Int) -> String { "\(digits) digits" }
    static func periodValue(_ seconds: Int) -> String { "\(seconds) s" }
    static func algorithmName(_ algorithm: LuskoOTPAlgorithm) -> String {
        switch algorithm {
        case .sha1: return "SHA-1"
        case .sha256: return "SHA-256"
        case .sha512: return "SHA-512"
        }
    }

    // Export and its file.
    static let reasonExport = "export your one-time codes"
    static let exportEllipsis = "Export…"
    static let exportTitle = "Export one-time codes"
    static let exportIntro = "Saves every account and its key in one encrypted file, to add on another Mac. "
        + "Anyone with the file and the passphrase can make your codes. Lusko cannot recover a forgotten passphrase."
    static let exportFieldLabel = "Passphrase"
    static let exportRepeatLabel = "Again"
    static let exportHint = "At least 12 characters, typed the same twice."
    static let exportSave = "Save…"
    static let exportKeyMissing = "One account has no key in the Keychain, so nothing was exported. Delete that account and try again."
    static let exportNotSaved = "The file could not be saved, so nothing was exported."
    static func exported(_ count: Int) -> String { count == 1 ? "Exported 1 account." : "Exported \(count) accounts." }
    static let fileTitle = "Open an export file"
    static let fileDetail = "A file saved with Export on another Mac."
    static let filePassphraseTitle = "Enter the file's passphrase"
    static let fileOpen = "Open"
    static let exportUnreadable = "That file could not be read."
    static func exportFailure(_ failure: LuskoOTPExport.Failure) -> String {
        switch failure {
        case .notAnExport: return "That is not a one-time codes export."
        case .newerVersion: return "That file was made by a newer Lusko. Update Lusko, then try again."
        case .cannotOpen: return "That passphrase does not open the file, or the file was changed."
        case .failed: return exportUnreadable
        }
    }

    // Add sheet. Scan and import errors are Track C's (`scanNoCode`, `scanNotOTP`, `importError`, ...).
    static let addTitle = "Add an account"
    static let addIntro = "When you turn on two-step sign-in, the website shows a QR code and a setup key. Use either one. "
        + "Keep the site’s recovery codes too: these accounts are not in Lusko's backups or sync. To move them, use Export on the One-time codes page."
    static let scanTitle = "Scan QR code on screen"
    static let scanDetail = "Select the QR code the website shows. Needs Screen Recording."
    static let pasteTitle = "Paste setup link"
    static let pasteDetail = "An otpauth:// link, or a Google Authenticator export."
    static let manualTitle = "Enter key manually"
    static let manualDetail = "The setup key the website shows under its QR code."
    static let openScreenRecording = "Open System Settings"
    static let pasteFieldLabel = "Setup link"
    static let pastePlaceholder = "otpauth://…"
    static let pasteNote = "The link stays hidden while you paste it, because it contains the key. Lusko clears it from the clipboard once it is added."
    static let issuer = "Website"
    static let issuerPlaceholder = "GitHub"
    static let account = "Account"
    static let accountPlaceholder = "you@example.com"
    static let key = "Setup key"
    static let keyPlaceholder = "JBSW Y3DP EHPK 3PXP"
    static let advanced = "Advanced"
    static let advancedNote = "Change these only if the website lists other values. Wrong values make wrong codes."
    static let back = "Back"
    static let cancel = "Cancel"
    static let continueButton = "Continue"
    static let done = "Done"
    static let save = "Save"

    static func keyCheck(_ check: LuskoOTPKeyCheck) -> String? {
        switch check {
        case .empty: return nil
        case .valid: return "Looks like a valid key."
        case .badCharacters: return "Keys use only the letters A to Z and the digits 2 to 7."
        case .incomplete: return "Part of the key seems to be missing. Check you have all of it."
        case .tooShort: return "That key is too short. Keys are at least 16 characters."
        case .tooLong: return "That key is too long to be a setup key."
        }
    }

    // Review step
    static func foundTitle(_ count: Int) -> String { count == 1 ? "Found 1 account" : "Found \(count) accounts" }
    static let reviewIntro = "Choose what to add. Keys are never shown."
    static func batchMore(_ missing: Int) -> String {
        missing == 1 ? "This export has 1 more QR code. Scan or paste it to add it here."
                     : "This export has \(missing) more QR codes. Scan or paste each one to add it here."
    }
    static let scanNext = "Scan Next"
    static let pasteNext = "Paste Next"
    static let alreadyAdded = "Already added"
    static func addCount(_ count: Int) -> String { count == 1 ? "Add 1 account" : "Add \(count) accounts" }
    static let nothingNew = "Nothing new to add. Every account here is already in Lusko."
    static func include(_ name: String) -> String { "Add \(name)" }
    static func saveFailed(_ status: Int32?) -> String {
        guard let status else { return "Couldn't save to the Keychain." }
        return "Couldn't save to Keychain (OSStatus \(status))."
    }
    static func savePartly(_ added: Int, of total: Int, _ status: Int32?) -> String {
        "Added \(added) of \(total). " + saveFailed(status)
    }

    // Edit and delete
    static let editTitle = "Edit account"
    static func deleteTitle(_ issuer: String) -> String { "Delete \(issuer)?" }
    static func deleteBody(_ issuer: String) -> String {
        "If this is your only copy you may lose access to \(issuer). Lusko can't show or export the key, so turn off two-step sign-in on the website first, or make sure another app has it."
    }

    // MARK: Import (Track C)

    /// The line on the selection overlay while a setup QR code is being chosen.
    static let scanPurpose = "Drag over the QR code. Nothing is copied."

    static func importError(_ error: LuskoOTPImportError) -> String {
        switch error {
        case .empty: return "There is nothing to import."
        case .tooLarge: return "That is too long to be a setup link."
        case .notAnOTPLink: return "That is not a setup link. It should start with otpauth://."
        case .malformed: return "The setup link is damaged or incomplete."
        case .unsupportedType: return "Counter-based (HOTP) codes are not supported yet. Only time-based codes are."
        case .missingSecret: return "The setup link has no key."
        case .badSecret: return "The key is not valid. It should use the letters A to Z and the digits 2 to 7."
        case .secretLength: return "The key is too short or too long to be a real one."
        case .badAlgorithm: return "This code uses a method Lusko does not support. It handles SHA-1, SHA-256 and SHA-512."
        case .badDigits: return "This code does not have 6 or 8 digits, so Lusko cannot show it."
        case .badPeriod: return "This code does not refresh every 30 or 60 seconds, so Lusko cannot show it."
        }
    }

    static func skipReason(_ reason: LuskoOTPSkipReason) -> String {
        switch reason {
        case .hotp: return "Counter-based code, not supported"
        case .md5: return "Uses MD5, not supported"
        case .badDigits: return "Not 6 or 8 digits"
        case .badSecret: return "Key is missing or not valid"
        case .secretLength: return "Key is too short or too long"
        }
    }

    static let scanNoCode = "No QR code found there. Try dragging a little wider."
    static let scanNotOTP = "That QR code is not a setup code for one-time codes."
    static let scanCaptureFailed = "Couldn't read the screen. Try again."
    static let scanNeedsPermission = "Lusko needs Screen Recording permission to read a QR code on screen."

    static func batchPosition(index: Int, size: Int) -> String { "Batch \(index + 1) of \(size)" }
}
