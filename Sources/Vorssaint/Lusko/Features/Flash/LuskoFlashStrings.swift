// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, slice I5. English copy for Lusko Flash. Foundation only, so the test binary can pin the
// wording the safety rules depend on (the typed-confirmation sentence, the refusal reasons).

import Foundation

enum LuskoFlashStrings {
    static let title = "Flash"
    static var summary: String {
        LuskoToolWords.text("Write a disk image to a USB stick or SD card. Asks for your administrator password each time; nothing stays running afterwards.")
    }

    // MARK: steps
    static var stepImage: String { LuskoToolWords.text("Image") }
    static var stepDrive: String { LuskoToolWords.text("Drive") }
    static var stepConfirm: String { LuskoToolWords.text("Confirm") }
    static var stepWrite: String { LuskoToolWords.text("Write") }

    static var chooseImage: String { LuskoToolWords.text("Choose image…") }
    static var dropHere: String { LuskoToolWords.text("Drop an image here, or choose one") }
    static var supportedFormats: String { LuskoToolWords.text("Supported: .img  .iso  .bin  .raw  .dd  .gz  .bz2  .xz  .zip  .dmg  .7z  .tar.*  .rar") }
    static var readingImage: String { LuskoToolWords.text("Reading the image") }
    static var readingImageDetail: String { LuskoToolWords.text("Checking the whole image before anything is erased, so a damaged file is found now.") }
    static var changeImage: String { LuskoToolWords.text("Change image") }
    static var chooseDrive: String { LuskoToolWords.text("Choose a drive") }
    static var noDrives: String { LuskoToolWords.text("No drive found. Plug in a USB stick or insert an SD card.") }
    static var refresh: String { LuskoToolWords.text("Refresh") }
    static var flashButton: String { LuskoToolWords.text("Flash!") }
    static var back: String { LuskoToolWords.text("Back") }
    static var cancel: String { LuskoToolWords.text("Cancel") }
    static var flashAnother: String { LuskoToolWords.text("Flash another") }
    static var startOver: String { LuskoToolWords.text("Start over") }
    static var verify: String { LuskoToolWords.text("Validate after writing") }
    static var skipValidation: String { LuskoToolWords.text("Skip validation") }
    static var verifyNote: String { LuskoToolWords.text("Reads the drive back and compares it with the image. A drive's own cache can still answer; unplug and re-insert to be certain.") }

    // MARK: confirm sheet
    static var confirmTitle: String { LuskoToolWords.text("Erase this drive?") }
    static var confirmErase: String { LuskoToolWords.text("Erase and write") }
    static func confirmBody(image: String, drive: String) -> String {
        String(format: LuskoToolWords.text("Everything on %@ will be erased and replaced with %@. This cannot be undone."), drive, image)
    }
    static func typePrompt(name: String) -> String {
        String(format: LuskoToolWords.text("Type %@ to confirm."), name)
    }
    static var mountedVolumes: String { LuskoToolWords.text("Mounted volumes that will be unmounted") }
    static var adminNote: String { LuskoToolWords.text("You will be asked for your administrator password next.") }

    // MARK: phases
    static var phaseDecompressing: String { LuskoToolWords.text("Decompressing") }
    static var phaseFlashing: String { LuskoToolWords.text("Flashing") }
    static var phaseVerifying: String { LuskoToolWords.text("Validating") }
    static var phaseFinishing: String { LuskoToolWords.text("Finishing") }
    static var authorising: String { LuskoToolWords.text("Waiting for your administrator password…") }
    static var preparing: String { LuskoToolWords.text("Preparing the drive…") }

    // MARK: result
    static var successTitle: String { LuskoToolWords.text("Flash complete") }
    static var successDetail: String { LuskoToolWords.text("The drive was written and ejected. You can unplug it now.") }
    static var successUnverifiedDetail: String { LuskoToolWords.text("The drive was written and ejected without validation. You can unplug it now.") }
    static var ejectFailedTitle: String { LuskoToolWords.text("Flash complete, but the drive did not eject") }
    static var ejectFailedDetail: String { LuskoToolWords.text("The image was written and validated. Eject the drive in Finder before you unplug it.") }
    static var failureTitle: String { LuskoToolWords.text("Flash failed") }
    static var cancelledTitle: String { LuskoToolWords.text("Flash cancelled") }
    static var notAuthorisedTitle: String { LuskoToolWords.text("Not authorised") }
    static var notAuthorisedDetail: String { LuskoToolWords.text("The administrator password was not provided. Nothing was written.") }
    static var nothingWritten: String { LuskoToolWords.text("Nothing was written to the drive.") }
    static var partlyWritten: String { LuskoToolWords.text("The drive may be partly written and will not work until it is flashed again.") }

    // MARK: expand, restore, clone, multi-target (I7.6)
    static var phaseExpanding: String { LuskoToolWords.text("Growing the partition") }
    static var expandChecking: String { LuskoToolWords.text("Checking the filesystem") }
    static var expandGrowing: String { LuskoToolWords.text("Growing the filesystem") }
    static var expandCheckingResult: String { LuskoToolWords.text("Checking the grown filesystem") }
    static var expandTitle: String { LuskoToolWords.text("Grow the Linux partition to fill the drive") }
    static var expandDetail: String { LuskoToolWords.text("After the image is written and validated, the last ext partition and its filesystem are grown to the end of the drive.") }
    static var expandLater: String { LuskoToolWords.text("On a Raspberry Pi the partition can still be grown on first boot (raspi-config, Advanced Options, Expand Filesystem).") }
    static var expandHelperMissing: String { LuskoToolWords.text("the filesystem tools are not installed in this copy of Lusko") }
    static var expandNeedsValidation: String { LuskoToolWords.text("growing the partition needs the write to be validated") }
    static var expandNothingToGrow: String { LuskoToolWords.text("the drive is not larger than the image") }
    static var notExpandedTitle: String { LuskoToolWords.text("Flash complete, but the partition was not grown") }
    static var sourceBusy: String { LuskoToolWords.text("The drive being copied is in use and could not be unmounted. Close anything using it and try again.") }
    static func partialTitle(good: Int, total: Int) -> String {
        String(format: LuskoToolWords.text("%d of %d drives were written"), good, total)
    }
    static func multiPhrase(count: Int) -> String { String(format: LuskoToolWords.text("erase %d drives"), count) }
    static func multiLabel(count: Int) -> String { String(format: LuskoToolWords.text("%d drives"), count) }
    static var successMultiDetail: String { LuskoToolWords.text("Every drive was written and validated, and ejected. You can unplug them now.") }
    static var tooManyDrives: String { LuskoToolWords.text("At most 8 drives can be written at once.") }
    static var chooseSourceDrive: String { LuskoToolWords.text("Choose the drive to copy") }
    static var cloneSourceHint: String { LuskoToolWords.text("The whole drive is copied, byte for byte, onto each drive you choose next. The drive being copied is not changed.") }
    static var sidecarDamaged: String { LuskoToolWords.text("The backup file is damaged") }

    // MARK: quit gate
    static var quitTitle: String { LuskoToolWords.text("A drive is being written") }
    static var quitBody: String { LuskoToolWords.text("Quitting now leaves the drive partially written.") }
    static var quitKeep: String { LuskoToolWords.text("Keep Flashing") }
    static var quitAnyway: String { LuskoToolWords.text("Quit Anyway") }

    // MARK: settings
    static var settingsTitle: String { LuskoToolWords.text("Options") }
    static var trimTitle: String { LuskoToolWords.text("Trim unused space in ext partitions") }
    static var trimUnavailable: String { LuskoToolWords.text("Not offered: every byte of the image is written. To keep images small, back up with Shrink Linux partitions on.") }
    static var decompressFirstTitle: String { LuskoToolWords.text("Decompress the image first") }
    static var decompressFirstDetail: String { LuskoToolWords.text("Unpacks compressed images to a temporary file before writing, so the write is not slowed by decoding. Needs free disk space.") }
    static var notificationsTitle: String { LuskoToolWords.text("Desktop notification when finished") }
    static var notificationsDetail: String { LuskoToolWords.text("Posts a notification when a flash succeeds or fails.") }
    static var allowHTTPTitle: String { LuskoToolWords.text("Allow unencrypted downloads") }
    static var allowHTTPDetail: String { LuskoToolWords.text("Lets Flash from a URL use plain http:// addresses, never with a username or password. Anyone on the network could change the image on the way.") }
    static var extraFreeTitle: String { LuskoToolWords.text("Free space left after shrinking") }
    static var extraFreeDetail: String { LuskoToolWords.text("Room kept inside a shrunk Linux partition so the system can still start and write its logs.") }
    static var keepRawTitle: String { LuskoToolWords.text("Keep the unshrunk image") }
    static var keepRawDetail: String { LuskoToolWords.text("Leaves the full-size .raw.img beside a shrunk backup as well. Needs as much space as the drive.") }

    // MARK: write image: other sources (I7.7)
    static var fromURLTitle: String { LuskoToolWords.text("Flash from a URL") }
    static var fromURLDetail: String { LuskoToolWords.text("Download an image over HTTPS") }
    static var cloneTitle: String { LuskoToolWords.text("Clone a drive") }
    static var cloneDetail: String { LuskoToolWords.text("Copy one drive onto others") }
    static var downloadButton: String { LuskoToolWords.text("Download") }
    static var downloading: String { LuskoToolWords.text("Downloading the image") }

    // MARK: restore (I7.7)
    static var dropBackup: String { LuskoToolWords.text("Drop a backup here, or choose one") }
    static var chooseBackup: String { LuskoToolWords.text("Choose backup…") }
    static var backupFormats: String { LuskoToolWords.text("Backups made by Lusko, and .img  .zip  .gz  .xz  .bz2  .lz  .7z  .tar.*  .rar") }
    static var readingBackup: String { LuskoToolWords.text("Reading the backup") }
    static var readingBackupDetail: String { LuskoToolWords.text("Checking it against its checksum file before anything is erased.") }

    static var notBuiltIn: String { LuskoToolWords.text("This build does not include Flash") }
    static var helperMissing: String { LuskoToolWords.text("Flash unavailable: helper missing or out of date") }
    static var notInApplications: String {
        LuskoToolWords.text("Flash only runs from an app in /Applications, where an administrator controls who can change it.")
    }
    static var moveToApplications: String { LuskoToolWords.text("Copy to Applications and Reopen") }
    static var copyingToApplications: String { LuskoToolWords.text("Copying Lusko to Applications…") }
    static var alreadyInApplications: String {
        LuskoToolWords.text("There is already a Lusko in Applications. Quit this one and open that one.")
    }
    static var copyToApplicationsFailed: String {
        LuskoToolWords.text("Lusko could not copy itself to Applications. Drag it there in Finder, then open that copy.")
    }
    static var busy: String { LuskoToolWords.text("A flash is already running.") }
}
