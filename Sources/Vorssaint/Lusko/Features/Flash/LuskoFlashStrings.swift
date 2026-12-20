// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, slice I5. English copy for Lusko Flash. Foundation only, so the test binary can pin the
// wording the safety rules depend on (the typed-confirmation sentence, the refusal reasons).

import Foundation

enum LuskoFlashStrings {
    static let title = "Flash"
    static let summary =
        "Write a disk image to a USB stick or SD card. Asks for your administrator password each time; nothing stays running afterwards."

    // MARK: steps
    static let stepImage = "Image"
    static let stepDrive = "Drive"
    static let stepConfirm = "Confirm"
    static let stepWrite = "Write"

    static let chooseImage = "Choose image…"
    static let dropHere = "Drop an image here, or choose one"
    static let supportedFormats = "Supported: .img  .iso  .bin  .raw  .dd  .gz  .bz2  .xz  .zip  .dmg  .7z  .tar.*  .rar"
    static let readingImage = "Reading the image"
    static let readingImageDetail = "Checking the whole image before anything is erased, so a damaged file is found now."
    static let changeImage = "Change image"
    static let chooseDrive = "Choose a drive"
    static let noDrives = "No drive found. Plug in a USB stick or insert an SD card."
    static let refresh = "Refresh"
    static let flashButton = "Flash!"
    static let back = "Back"
    static let cancel = "Cancel"
    static let flashAnother = "Flash another"
    static let startOver = "Start over"
    static let verify = "Validate after writing"
    static let skipValidation = "Skip validation"
    static let verifyNote = "Reads the drive back and compares it with the image. A drive's own cache can still answer; unplug and re-insert to be certain."

    // MARK: confirm sheet
    static let confirmTitle = "Erase this drive?"
    static let confirmErase = "Erase and write"
    static func confirmBody(image: String, drive: String) -> String {
        "Everything on \(drive) will be erased and replaced with \(image). This cannot be undone."
    }
    static func typePrompt(name: String) -> String {
        "Type \(name) to confirm."
    }
    static let mountedVolumes = "Mounted volumes that will be unmounted"
    static let adminNote = "You will be asked for your administrator password next."

    // MARK: phases
    static let phaseDecompressing = "Decompressing"
    static let phaseFlashing = "Flashing"
    static let phaseVerifying = "Validating"
    static let phaseFinishing = "Finishing"
    static let authorising = "Waiting for your administrator password…"
    static let preparing = "Preparing the drive…"

    // MARK: result
    static let successTitle = "Flash complete"
    static let successDetail = "The drive was written and ejected. You can unplug it now."
    static let successUnverifiedDetail = "The drive was written and ejected without validation. You can unplug it now."
    static let ejectFailedTitle = "Flash complete, but the drive did not eject"
    static let ejectFailedDetail = "The image was written and validated. Eject the drive in Finder before you unplug it."
    static let failureTitle = "Flash failed"
    static let cancelledTitle = "Flash cancelled"
    static let notAuthorisedTitle = "Not authorised"
    static let notAuthorisedDetail = "The administrator password was not provided. Nothing was written."
    static let nothingWritten = "Nothing was written to the drive."
    static let partlyWritten = "The drive may be partly written and will not work until it is flashed again."

    // MARK: expand, restore, clone, multi-target (I7.6)
    static let phaseExpanding = "Growing the partition"
    static let expandChecking = "Checking the filesystem"
    static let expandGrowing = "Growing the filesystem"
    static let expandCheckingResult = "Checking the grown filesystem"
    static let expandTitle = "Grow the Linux partition to fill the drive"
    static let expandDetail = "After the image is written and validated, the last ext partition and its filesystem are grown to the end of the drive."
    static let expandLater = "On a Raspberry Pi the partition can still be grown on first boot (raspi-config, Advanced Options, Expand Filesystem)."
    static let expandHelperMissing = "the filesystem tools are not installed in this copy of Lusko"
    static let expandNeedsValidation = "growing the partition needs the write to be validated"
    static let expandNothingToGrow = "the drive is not larger than the image"
    static let notExpandedTitle = "Flash complete, but the partition was not grown"
    static let sourceBusy = "The drive being copied is in use and could not be unmounted. Close anything using it and try again."
    static func partialTitle(good: Int, total: Int) -> String { "\(good) of \(total) drives were written" }
    static func multiPhrase(count: Int) -> String { "erase \(count) drives" }
    static func multiLabel(count: Int) -> String { "\(count) drives" }
    static let successMultiDetail = "Every drive was written and validated, and ejected. You can unplug them now."
    static let tooManyDrives = "At most 8 drives can be written at once."
    static let chooseSourceDrive = "Choose the drive to copy"
    static let cloneSourceHint = "The whole drive is copied, byte for byte, onto each drive you choose next. The drive being copied is not changed."
    static let sidecarDamaged = "The backup file is damaged"

    // MARK: quit gate
    static let quitTitle = "A drive is being written"
    static let quitBody = "Quitting now leaves the drive partially written."
    static let quitKeep = "Keep Flashing"
    static let quitAnyway = "Quit Anyway"

    // MARK: settings
    static let settingsTitle = "Options"
    static let trimTitle = "Trim unused space in ext partitions"
    static let trimUnavailable = "Not offered: every byte of the image is written. To keep images small, back up with Shrink Linux partitions on."
    static let decompressFirstTitle = "Decompress the image first"
    static let decompressFirstDetail = "Unpacks compressed images to a temporary file before writing, so the write is not slowed by decoding. Needs free disk space."
    static let notificationsTitle = "Desktop notification when finished"
    static let notificationsDetail = "Posts a notification when a flash succeeds or fails."
    static let allowHTTPTitle = "Allow unencrypted downloads"
    static let allowHTTPDetail = "Lets Flash from a URL use plain http:// addresses, never with a username or password. Anyone on the network could change the image on the way."
    static let extraFreeTitle = "Free space left after shrinking"
    static let extraFreeDetail = "Room kept inside a shrunk Linux partition so the system can still start and write its logs."
    static let keepRawTitle = "Keep the unshrunk image"
    static let keepRawDetail = "Leaves the full-size .raw.img beside a shrunk backup as well. Needs as much space as the drive."

    // MARK: write image: other sources (I7.7)
    static let fromURLTitle = "Flash from a URL"
    static let fromURLDetail = "Download an image over HTTPS"
    static let cloneTitle = "Clone a drive"
    static let cloneDetail = "Copy one drive onto others"
    static let downloadButton = "Download"
    static let downloading = "Downloading the image"

    // MARK: restore (I7.7)
    static let dropBackup = "Drop a backup here, or choose one"
    static let chooseBackup = "Choose backup…"
    static let backupFormats = "Backups made by Lusko, and .img  .zip  .gz  .xz  .bz2  .lz  .7z  .tar.*  .rar"
    static let readingBackup = "Reading the backup"
    static let readingBackupDetail = "Checking it against its checksum file before anything is erased."

    static let notBuiltIn = "This build does not include Flash"
    static let helperMissing = "Flash unavailable: helper missing or out of date"
    static let notInApplications =
        "Flash only runs from an app in /Applications, where an administrator controls who can change it."
    static let busy = "A flash is already running."
}
