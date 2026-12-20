// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G's user-visible strings, in a file of ours (English only, never in
// upstream's localisation files). Written fresh: nothing here is copied from
// any other screenshot tool (docs/lusko/WPG-SHOTTR.md, clean-room banner).

import Foundation

enum LuskoCapturePlusStrings {
    static let title = "Capture+"
    static let summary =
        "Send a screenshot straight to a folder you choose or to your MEGA account, and hide "
        + "the built-in cloud share link. Nothing is sent anywhere until you pick a destination."

    // MARK: Settings

    static let destinationsHeader = "Send to"
    static let noDestinations =
        "No destinations yet. Add a folder, then use Send to on the preview, in the editor or in the history."
    static let addFolder = "Add folder…"
    static let chooseAgain = "Choose again…"
    static let remove = "Remove"
    static let makeDefault = "Use as default"
    static let isDefault = "Default"
    static let pickerMessage = "Choose the folder screenshots should be sent to."
    static let pickerPrompt = "Choose"
    static let hideShareToggle = "Hide the built-in cloud share"
    static let hideShareDetail =
        "While Capture+ is installed the screenshot and recording share links are "
        + "switched off and their settings are hidden. Uninstalling Capture+ puts "
        + "your earlier choices back."
    static let folderMissing = "Folder missing"
    static let folderMissingDetail = "Folder missing. Choose it again; nothing is sent anywhere else."
    static let unsupportedKind = "Not supported by this build"

    // MARK: Send

    static let sendMenu = "Send to"
    static let sendNone = "No destinations. Add one in Settings."
    static let sendHelp = "Send this capture to a folder"
    static let sentFormat = "Sent to %@"
    static let sendFailedFormat = "Could not send: %@"

    static func reason(_ failure: LuskoSendFailure) -> String {
        switch failure {
        case .folderMissing: return "the folder is missing"
        case .notWritable: return "the folder is not writable"
        case .noImage: return "there is no image to send"
        case .couldNotWrite: return "the file could not be written"
        case .noFreeName: return "no free file name was found"
        case .mega(let error): return megaReason(error)
        }
    }

    // MARK: MEGA (docs/lusko/WPG-SHOTTR.md §5.3.7)

    static let megaNotInBuild = "This build does not include MEGA"
    static let megaAdd = "Add MEGA…"
    static let megaSignIn = "Sign in…"
    static let megaSignOut = "Sign out"
    static let megaSignedOutBadge = "Signed out of MEGA"
    static let megaKeychainNote =
        "Lusko keeps a MEGA session in your Keychain, not your password. Sign out in Settings to remove it."
    static let megaEmail = "MEGA email"
    static let megaPassword = "Password"
    static let megaCode = "6-digit code"
    static let megaCodeNeeded = "MEGA asked for your 2-step verification code."
    static let megaSigningIn = "Signing in…"
    static let megaLoadingFolders = "Loading your MEGA folders…"
    static let megaChooseFolder = "Choose the MEGA folder for screenshots"
    static let megaUseThisFolder = "Use this folder"
    static let megaUseDefaultFolder = "Use /Lusko/Screenshots (created when first needed)"
    static let megaNewFolder = "New folder…"
    static let megaNewFolderName = "Folder name"
    static let megaUp = "Up"
    static let megaCancel = "Cancel"
    static let megaExportSwitch = "Copy a public link after upload"
    static let megaExportDetail = "Anyone with the link can open the file."
    static let megaFolderGoneDetail = "The MEGA folder is gone. Choose it again."
    static let megaChooseFolderAgain = "Choose folder…"
    static let megaUninstallTitle = "Remove your MEGA sign-in?"
    static let megaUninstallBody =
        "Capture+ was uninstalled. Lusko can delete the saved MEGA session from your Keychain and its "
        + "local MEGA cache now. If you keep it, installing Capture+ again signs you back in."
    static let megaUninstallRemove = "Remove sign-in"
    static let megaUninstallKeep = "Keep"
    static let megaConfirmTitle = "Create a public MEGA link?"
    static let megaConfirmBody =
        "Anyone who has the link can open this screenshot, and the link stays valid until you remove "
        + "the file on MEGA. By creating it you confirm you may share this image (MEGA's terms and "
        + "copyright policy apply). Lusko asks this once for this destination."
    static let megaConfirmCreate = "Create link"
    static let megaConfirmSkip = "Don't create a link"
    static let megaCopied = "MEGA link copied"
    static let megaUploadedFormat = "Uploaded to %@"
    static let megaConnecting = "Connecting to MEGA…"
    static let megaUploadingFormat = "Uploading to MEGA · %d%%"
    static let megaFinishing = "Finishing on MEGA…"
    static let megaLinking = "Creating the link…"
    static let megaCancelButton = "Cancel"
    static let megaOtherAccountRow = "Signed in to MEGA as another account"
    static let wrongCodeInline = "That code was wrong. Try the current one."
    static let wrongPasswordInline = "Email or password is wrong."
    static func megaSignedInAs(_ masked: String) -> String { "Signed in as \(masked)" }
    static func megaReplaceNote(_ masked: String) -> String {
        "Signing in replaces the saved MEGA session for \(masked)."
    }

    static func megaReason(_ error: LuskoMegaError) -> String {
        switch error {
        case .sdkNotLinked: return "this build does not include MEGA"
        case .network: return "no network"
        case .notSignedIn: return "you are signed out of MEGA. Sign in again in Settings"
        case .sessionExpired: return "you were signed out of MEGA. Sign in again in Settings"
        case .twoFactorRequired: return "MEGA needs your 2-step verification code"
        case .wrongCode: return "the code was wrong"
        case .wrongPassword: return "the email or password is wrong"
        case .overQuota: return "MEGA storage is full"
        case .accountBlocked: return "the MEGA account is blocked"
        case .rateLimited: return "MEGA is limiting requests. Try again in a minute"
        case .transient: return "MEGA did not answer. Try again"
        case .folderGone: return "the MEGA folder is gone. Choose it again in Settings"
        case .folderNotWritable: return "the MEGA folder is not writable"
        case .otherAccount: return "signed in to MEGA as another account. Check Settings"
        case .localFileMissing: return "the capture could not be read"
        case .cancelled: return "cancelled"
        case .linkInvalid: return "MEGA returned a link that is not a MEGA file link"
        case .server(let code): return "MEGA error \(code)"
        }
    }

    // MARK: Colour inspector (G2)

    static let inspect = "Inspect colours"
    static let inspectHelp = "Open this capture in the colour inspector"
    static let inspectorTitle = "Colour Inspector"
    static let underPointer = "Under pointer"
    static let textColour = "Text colour"
    static let averageColour = "Average of selection"
    static let noSelection = "Drag to select an area"
    static let contrastHeader = "Contrast (WCAG 2.x)"
    static let foreground = "Foreground"
    static let background = "Background"
    static let notSet = "Not set"
    static let linearAverage = "Average in linear light"
    static let copyFormat = "Copy as"
    static let keyHelp =
        "Tab copies the colour, Shift-Tab the text colour, C the average. "
        + "F and B pick contrast colours, X swaps, K copies the result. "
        + "Arrows move one pixel (Shift ten), Esc clears or closes."
    static func copied(_ what: String, _ text: String) -> String { "\(what) copied: \(text)" }

    // MARK: Problems (config validation)

    static func problemFolderGone(_ label: String, _ path: String) -> String {
        "Destination \"\(label)\" points at \(path), which is not a folder any more. "
            + "Choose the folder again in Settings, Capture+."
    }
    static func problemRelativePath(_ label: String) -> String {
        "Destination \"\(label)\" has a path that is not absolute. Choose the folder again in Settings, Capture+."
    }
    static func problemDuplicateID(_ id: String) -> String {
        "Two destinations share the id \"\(id)\". Only the first is used; rename the other."
    }
    static func problemUnknownKind(_ kind: String) -> String {
        "A destination has the kind \"\(kind)\", which this build does not support. It is kept in the file and ignored."
    }
    static func problemDefaultUnknown(_ id: String) -> String {
        "defaultDestination is \"\(id)\", which matches no destination. Pick a default in Settings, Capture+."
    }
    static func problemMegaAccount(_ label: String) -> String {
        "MEGA destination \"\(label)\" has no account email. Remove it and add it again in Settings, Capture+."
    }
    static func problemMegaFolderPath(_ label: String) -> String {
        "MEGA destination \"\(label)\" has a folder path that is not absolute. Choose the folder again in Settings, Capture+."
    }
    static func problemWrongType(_ field: String) -> String {
        "\"\(field)\" has the wrong type and was ignored."
    }

    static func problemOutOfRange(_ field: String) -> String {
        "\"\(field)\" is outside 0.1 to 1.0 and was brought into range."
    }

    // MARK: Scripting (G4)

    static let scriptingHeader = "Scripts and Raycast"
    static let scriptingToggle = "Allow scripts and Raycast"
    static let scriptingDetail =
        "Lets AppleScript, Shortcuts and the Raycast extension take screenshots, open an image and list your "
        + "destinations and recent captures. macOS still asks once for each app that tries. Off until you turn it on."
    static let scriptingSendToggle = "Allow scripts to send"
    static let scriptingSendDetail =
        "Lets a script send the last capture to a destination you configured, by its id. A MEGA destination still "
        + "asks before it makes its first link. Off until you turn it on."
    static let scriptingNoUrlScheme =
        "There is no web link (URL scheme) for this: a web page could use one to capture or send without asking."
    static let windowHotkeyToggle = "Capture a window hotkey"
    static let windowHotkeyDetail =
        "Captures the frontmost window and then does what your screenshot default action does. "
        + "Needs Screen Recording permission."
    static let windowHotkeyRegistrationFailed = "That combination is taken by another app."
    static let raycastHeader = "Raycast"
    static let raycastDetail =
        "One extension holds the Float and the Capture+ commands. It installs from here or from Float's settings."

    // MARK: Output extras (G5)

    static let outputHeader = "Files and text"
    static let formatLabel = "Save and send as"
    static let formatPNG = "PNG"
    static let formatJPEG = "JPEG"
    static let formatDetail =
        "Applies to Save, Save As, the quick save, a pinned picture's Save, scripted saves and Send. "
        + "The copy you paste and the history stay PNG. A JPEG has no transparency, so it is painted on white."
    static let qualityLabel = "JPEG quality"
    static let ocrJoinToggle = "Copy recognised text as paragraphs"
    static let ocrJoinDetail =
        "Joins the lines of each paragraph into one, keeps blank lines between paragraphs, and mends words "
        + "split with a hyphen at a line end."
    static let openImage = "Open image…"
    static let openImageHelp = "Open an image file in the editor"
    static let openPrompt = "Open"
    static let openMessage = "Choose images to edit."
    static let openNotInstalled = "Install Capture+ in Lusko Settings to open images here."
    static let openSkippedFormat = "Opened %d; %d more were not opened (the limit is %d at once)."
    static let openRejectedFormat = "%d file(s) are not images Lusko can open."
    static let toolsMenu = "Capture+ tools"
    static let toolsHelp = "Resize, print, reset crop, open an image"
    static let resize = "Resize…"
    static let resizeTitle = "Resize image"
    static let resizeFlattenNote = "Annotations are flattened into the resized picture, which opens in a new editor. The original stays as it is."
    static let resizeWidth = "Width"
    static let resizeHeight = "Height"
    static let resizePercent = "Percent"
    static let resizeLock = "Keep proportions"
    static let resizeKeepOnScreen = "Keep size on screen (change density)"
    static let resizeApply = "Resize"
    static let resizeCancel = "Cancel"
    static let resizeFailed = "Could not resize this image"
    static let print = "Print…"
    static let printFailed = "Could not print this image"
    static let resetCrop = "Reset crop"
    static let resetCropNothing = "Nothing to reset"
    static let resetCropDone = "Back to the uncropped picture; Redo brings the crop back"
    static let copyJoinedText = "Copy selected text as one paragraph"
    static let pinEdit = "Edit"
    static let thumbnailOCR = "Copy text from this capture"
    static let thumbnailQR = "Read a QR code in this capture"
    static let noQR = "No QR code found"
    static func pixelsFormat(_ width: Int, _ height: Int) -> String { "\(width) x \(height) px" }

    // MARK: G7, auto-scrolling capture

    static let scrollHeader = "Scrolling capture"
    static let scrollAutoToggle = "Scroll for me"
    static let scrollAutoDetail =
        "Lusko scrolls the page while it captures, stops at the end, and joins the pictures. "
        + "Needs Accessibility access. Without it, or with this off, you scroll and press Done."
    static let scrollDirectionLabel = "Scroll toward"
    static let scrollDown = "The end (down)"
    static let scrollUp = "The start (up)"
    static let scrollCapLabel = "Tallest picture"
    static func scrollCapValue(_ pixels: Int) -> String { "\(pixels) px" }
    static let scrollCapDetail =
        "The capture stops there and keeps what it has. A very wide area stops sooner: one picture "
        + "never goes past 80 million pixels."

    // MARK: G6, capture extras

    static let shadowLabel = "Window shadow"
    static let shadowSystem = "As Lusko captures windows"
    static let shadowWith = "With shadow"
    static let shadowWithout = "Without shadow"
    static let shadowDetail =
        "With or without takes the window alone, so a sheet or dialog stacked on it is not "
        + "included. The first choice leaves window capture as it was."
    static let expandCanvas = "Expand canvas…"
    static let expandTitle = "Expand canvas"
    static let expandAllSides = "All sides"
    static let expandTop = "Top"
    static let expandLeft = "Left"
    static let expandBottom = "Bottom"
    static let expandRight = "Right"
    static let expandFill = "Fill"
    static let fillEdge = "Edge colour"
    static let fillWhite = "White"
    static let fillBlack = "Black"
    static let fillTransparent = "Transparent"
    static let expandApply = "Expand"
    static let expandInvalid = "Enter at least one size; the result must stay within 16384 pixels a side."
    static let expandFailed = "Could not expand this image"
    static func expandResultFormat(_ width: Int, _ height: Int) -> String { "Result: \(width) x \(height) px" }
    static let addCapture = "Add capture"
    static func addCaptureEdge(_ edge: LuskoCombineEdge) -> String {
        switch edge {
        case .right: return "To the right"
        case .below: return "Below"
        case .left: return "To the left"
        case .above: return "Above"
        }
    }
    static let addCaptureFailed = "Could not combine these pictures (too large?)"
    static let sourceNewCapture = "New area capture…"
    static let sourceClipboard = "From the clipboard"
    static let sourceFile = "From a file…"
    static let sourceHistory = "From the history"
    static let sourceHistoryEmpty = "No screenshots in the history"
    static let sourceNoClipboard = "The clipboard has no image"
    static let sourceUnreadable = "That picture could not be read"
    static let sourceFileMessage = "Choose the other picture."
    static let sourceNeedsPermission = "Lusko needs Screen Recording permission to capture"
    static let sourceAlreadyWaiting = "A capture for this is already waiting"
    static let beforeAfterGIF = "Before and after GIF"
    static let gifHold = "Show each picture for"
    static let gifBeforeIs = "The other picture is the \"before\":"
    static func holdFormat(_ seconds: Double) -> String { String(format: "%.1f s", locale: Locale.current, seconds) }
    static let gifFileName = "Before and after.gif"
    static let gifSaved = "GIF saved and copied"
    static let gifFailed = "Could not make a GIF of this image"
    static let gifWriteFailed = "The GIF could not be saved"
    static func gifFailure(_ refusal: LuskoGIFRefusal) -> String {
        switch refusal {
        case .tooFewFrames, .tooManyFrames, .emptyFrame, .encodeFailed: return gifFailed
        case .outputTooLarge: return "The GIF would be larger than 64 MB"
        case .overLimit: return "That picture is too large for a GIF"
        }
    }
}
