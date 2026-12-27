// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Share Files' words, in English and German. TEST-LINKED.

import Foundation

struct LuskoShareStrings: Equatable, Sendable {
    let language: AppLanguage

    static let english = LuskoShareStrings(language: .enUS)
    static var current: LuskoShareStrings { LuskoShareStrings(language: LuskoLocale.language) }

    fileprivate func t(_ english: String, _ german: String) -> String { language == .de ? german : english }

    var title: String { t("Share Files", "Dateien teilen") }
    var summary: String {
        t("Upload a copy to your own cloud and get a link to it. This uses the network.",
          "Lädt eine Kopie in deine eigene Cloud und gibt dir einen Link dazu. Dafür wird das Netzwerk genutzt.")
    }
    var zipBaseName: String { t("Shared files", "Geteilte Dateien") }
    var turnOnFirst: String {
        t("Turn on Share Files in Lusko first.", "Aktiviere zuerst „Dateien teilen“ in Lusko.")
    }
    var linkCopied: String { t("Link copied", "Link kopiert") }
    var fullLinkCopied: String {
        t("The short link is not available, so the full link was copied.",
          "Der Kurzlink ist nicht verfügbar, deshalb wurde der vollständige Link kopiert.")
    }
    func leftOut(_ count: Int) -> String {
        t("Not included: \(count) link(s) or special file(s). Only real files are shared.",
          "Nicht enthalten: \(count) Verknüpfung(en) oder Spezialdatei(en). Nur echte Dateien werden geteilt.")
    }
    var linkChanged: String {
        t("The link changed, so the new one was copied.",
          "Der Link hat sich geändert, deshalb wurde der neue kopiert.")
    }
    var stopped: String {
        t("Sharing stopped and the uploaded copy was deleted.", "Freigabe beendet und hochgeladene Kopie gelöscht.")
    }
    var shortLinkRemains: String {
        t("The short link could not be removed yet. Lusko will try again.",
          "Der Kurzlink konnte noch nicht entfernt werden. Lusko versucht es erneut.")
    }
    var copyRemains: String {
        t("The uploaded copy could not be deleted yet, so its link may still work. Lusko will try again.",
          "Die hochgeladene Kopie konnte noch nicht gelöscht werden, der Link funktioniert vielleicht noch. Lusko versucht es erneut.")
    }

    func note(_ note: LuskoShareNote) -> String {
        switch note {
        case .changed:
            return t("The copy in your cloud is not the one Lusko uploaded any more, so it was left there. Its link may still work.",
                     "Die Kopie in deiner Cloud ist nicht mehr die von Lusko hochgeladene und wurde deshalb nicht gelöscht. Der Link funktioniert vielleicht noch.")
        case .missing:
            return t("Lusko could not find the copy. If it was moved or renamed, its link may still work; check your cloud.",
                     "Lusko hat die Kopie nicht gefunden. Wurde sie verschoben oder umbenannt, funktioniert der Link vielleicht noch; prüfe deine Cloud.")
        case .otherFiles:
            return t("The folder has other files in it, so it was kept. Its link may still show them.",
                     "Im Ordner liegen weitere Dateien, deshalb wurde er behalten. Sein Link zeigt sie vielleicht noch.")
        case .accountGone:
            return t("The cloud account was removed from Lusko. Delete the copy in “Lusko Shared” yourself.",
                     "Das Cloud-Konto wurde aus Lusko entfernt. Lösche die Kopie in „Lusko Shared“ selbst.")
        }
    }

    func error(_ error: LuskoShareError) -> String {
        switch error {
        case .noAccount:
            return t("Add a Dropbox, Google Drive, OneDrive or S3 account in Cloud Mount first.",
                     "Füge zuerst in „Cloud-Laufwerke“ ein Dropbox-, Google-Drive-, OneDrive- oder S3-Konto hinzu.")
        case .chooseBucket:
            return t("Choose which bucket the copies go to.", "Wähle den Bucket für die Kopien.")
        case .nothingToShare:
            return t("There is nothing to share there.", "Dort gibt es nichts zu teilen.")
        case .unreadable(let name):
            return t("Lusko could not read “\(name)”.", "Lusko konnte „\(name)“ nicht lesen.")
        case .tooManyFiles:
            return t("That is too many files to share one by one. Turn on zipping and try again.",
                     "Das sind zu viele Dateien zum einzelnen Teilen. Aktiviere das Zippen und versuche es erneut.")
        case .changedWhileAsking:
            return t("Nothing was shared: the files or the account changed while Lusko was asking.",
                     "Es wurde nichts geteilt: Die Dateien oder das Konto haben sich während der Frage geändert.")
        case .ledger:
            return t("Lusko could not record the share, so nothing was uploaded.",
                     "Lusko konnte die Freigabe nicht speichern, deshalb wurde nichts hochgeladen.")
        case .helper:
            return t("The cloud helper could not start.", "Der Cloud-Helfer konnte nicht starten.")
        case .signIn:
            return t("Sign in to this account again in Cloud Mount.", "Melde dich in „Cloud-Laufwerke“ erneut bei diesem Konto an.")
        case .network:
            return t("The cloud could not be reached. Check your connection.", "Die Cloud ist nicht erreichbar. Prüfe deine Verbindung.")
        case .storageFull:
            return t("Your cloud storage is full.", "Dein Cloud-Speicher ist voll.")
        case .busy:
            return t("The provider is busy. Try again in a while.", "Der Anbieter ist ausgelastet. Versuche es später erneut.")
        case .refused:
            return t("The server did not accept the upload.", "Der Server hat den Upload nicht angenommen.")
        case .denied:
            return t("This account does not allow that.", "Dieses Konto erlaubt das nicht.")
        case .noLink:
            return t("The provider would not make a link. Your organization may not allow public links.",
                     "Der Anbieter wollte keinen Link erstellen. Deine Organisation erlaubt vielleicht keine öffentlichen Links.")
        case .failed:
            return t("The upload did not finish.", "Der Upload wurde nicht abgeschlossen.")
        case .cancelled:
            return t("Cancelled.", "Abgebrochen.")
        case .notFound:
            return t("That share is not in the list any more.", "Diese Freigabe ist nicht mehr in der Liste.")
        case .shortLinkUnavailable:
            return t("The short link is not available right now.", "Der Kurzlink ist gerade nicht verfügbar.")
        }
    }
}

// MARK: - The popover, the icon and the list

extension LuskoShareStrings {
    var dropTitle: String { t("Drop files to get a link", "Dateien hier ablegen") }
    var dropNow: String { t("Let go to share", "Loslassen zum Teilen") }
    var chooseFiles: String { t("Choose Files…", "Dateien wählen…") }
    var chooseFilesPrompt: String { t("Share", "Teilen") }
    var whatHappens: String {
        t("Uploads a copy to your cloud. Anyone with the link can open it.",
          "Lädt eine Kopie in deine Cloud. Jeder mit dem Link kann sie öffnen.")
    }
    var goesTo: String { t("Goes to", "Geht an") }
    var ends: String { t("Ends", "Endet") }
    var settings: String { t("Share Files settings", "Einstellungen für „Dateien teilen“") }
    var uploadingHeader: String { t("Uploading", "Wird hochgeladen") }
    var sharedHeader: String { t("Shared", "Geteilt") }
    var preparing: String { t("Reading the files…", "Dateien werden gelesen…") }
    var linking: String { t("Finishing…", "Wird abgeschlossen…") }
    func sent(_ sent: String, of total: String) -> String { t("\(sent) of \(total)", "\(sent) von \(total)") }
    var retry: String { t("Retry", "Erneut versuchen") }
    func uploadFailed(_ why: String) -> String { t("Upload failed. \(why)", "Upload fehlgeschlagen. \(why)") }
    var cancelUpload: String { t("Cancel upload", "Upload abbrechen") }

    var copyLink: String { t("Copy Link", "Link kopieren") }
    var copied: String { t("Copied", "Kopiert") }
    var copyFailed: String {
        t("The link could not be put on the clipboard. Click Copy Link to try again.",
          "Der Link konnte nicht in die Zwischenablage gelegt werden. Klicke auf „Link kopieren“, um es erneut zu versuchen.")
    }
    var getShortLink: String { t("Get short link", "Kurzlink holen") }
    var stopSharing: String { t("Stop Sharing", "Freigabe beenden") }
    var keepSharing: String { t("Keep", "Behalten") }
    var stopping: String {
        t("Stopping. Lusko keeps trying until the copy is gone.",
          "Wird beendet. Lusko versucht es, bis die Kopie weg ist.")
    }
    var iconProblemShort: String { t("Needs a look", "Bitte nachsehen") }
    var removeFromList: String { t("Remove from list", "Aus der Liste entfernen") }
    var dismiss: String { t("Dismiss", "Ausblenden") }

    /// What Stop sharing does, for the account the copy is in.
    func stopDetail(_ provider: LuskoCloudProviderKind) -> String {
        let what = t("The link stops working and the uploaded copy is deleted. Your original stays.",
                     "Der Link funktioniert nicht mehr und die hochgeladene Kopie wird gelöscht. Dein Original bleibt.")
        switch provider {
        case .dropbox:
            return what + " " + t("Dropbox keeps deleted files for a while, so you can still restore the copy there.",
                                  "Dropbox bewahrt gelöschte Dateien eine Weile auf, dort kannst du die Kopie noch wiederherstellen.")
        case .onedrive:
            return what + " " + t("It stays in the OneDrive recycle bin for a while, so you can still restore it there.",
                                  "Sie bleibt eine Weile im OneDrive-Papierkorb, dort kannst du sie noch wiederherstellen.")
        default:
            return what
        }
    }

    // MARK: How long

    /// After "Ends".
    func newExpiry(_ expiry: LuskoShareExpiry) -> String {
        switch expiry {
        case .day: return t("in 1 day", "in 1 Tag")
        case .week: return t("in 1 week", "in 1 Woche")
        case .month: return t("in 1 month", "in 1 Monat")
        case .never: return t("when you stop it", "wenn du sie beendest")
        }
    }

    /// In the settings and a share's own menu.
    func expiry(_ expiry: LuskoShareExpiry) -> String {
        switch expiry {
        case .day: return t("1 day", "1 Tag")
        case .week: return t("1 week", "1 Woche")
        case .month: return t("1 month", "1 Monat")
        case .never: return t("Until I stop it", "Bis ich sie beende")
        }
    }

    func timeLeft(_ end: Date?, now: Date) -> String {
        guard let end else { return t("Until you stop it", "Bis du sie beendest") }
        switch LuskoShareTimeLeft.make(until: end, now: now) {
        case .minutes(let count): return t("Ends in \(count) min", "Endet in \(count) Min.")
        case .hours(let count):
            return t("Ends in \(count) \(count == 1 ? "hour" : "hours")", "Endet in \(count) \(count == 1 ? "Stunde" : "Stunden")")
        case .days(let count):
            return t("Ends in \(count) \(count == 1 ? "day" : "days")", "Endet in \(count) \(count == 1 ? "Tag" : "Tagen")")
        case nil: return t("Ending now", "Endet jetzt")
        }
    }

    var changeEnd: String { t("Change when this link ends", "Ändern, wann dieser Link endet") }
    var endMenuHeader: String { t("End this link, counted from now", "Link beenden, ab jetzt gerechnet") }
    var laterEndNote: String {
        t("Ending later can change the link. The new one is copied.",
          "Ein späteres Ende kann den Link ändern. Der neue wird kopiert.")
    }

    // MARK: The icon

    var iconIdle: String { t("Share Files. Drop files here to get a link.", "Dateien teilen. Dateien hier ablegen, um einen Link zu bekommen.") }
    func iconUploading(_ percent: Int?) -> String {
        guard let percent else { return t("Share Files: uploading", "Dateien teilen: wird hochgeladen") }
        return t("Share Files: uploading, \(percent)%", "Dateien teilen: wird hochgeladen, \(percent) %")
    }
    var iconProblem: String { t("Share Files: something needs a look", "Dateien teilen: Bitte nachsehen") }

    // MARK: The note under the icon

    func uploading(_ name: String) -> String { t("Uploading “\(name)”", "„\(name)“ wird hochgeladen") }
    func uploadingTo(_ account: String) -> String {
        t("A copy goes to \(account). The link is copied when it is ready.",
          "Eine Kopie geht an \(account). Der Link wird kopiert, sobald er fertig ist.")
    }
}

// MARK: - Setting up

extension LuskoShareStrings {
    func setupTitle(_ setup: LuskoShareSetup) -> String {
        switch setup {
        case .ready: return title
        case .cannotRun: return t("This copy of Lusko cannot connect to clouds", "Diese Lusko-Version kann keine Cloud verbinden")
        case .cloudMountOff, .noAccount: return t("Connect your cloud first", "Verbinde zuerst deine Cloud")
        case .noneCanShare: return t("None of your accounts can make links", "Keines deiner Konten kann Links erstellen")
        case .chooseBucket: return t("Choose a bucket", "Wähle einen Bucket")
        }
    }

    func setupDetail(_ setup: LuskoShareSetup) -> String {
        switch setup {
        case .ready: return whatHappens
        case .cannotRun:
            return t("Its cloud helper is missing. Install Lusko again to share files.",
                     "Der Cloud-Helfer fehlt. Installiere Lusko neu, um Dateien zu teilen.")
        case .cloudMountOff, .noAccount:
            return t("Lusko does not store your files. They go to your own Dropbox, Google Drive, OneDrive or S3 storage, and the link comes from there. You add the account in Cloud Mount.",
                     "Lusko speichert deine Dateien nicht. Sie gehen in deine eigene Dropbox, Google Drive, OneDrive oder deinen S3-Speicher, und der Link kommt von dort. Das Konto fügst du in „Cloud-Laufwerke“ hinzu.")
        case .noneCanShare:
            return t("Links work with Dropbox, Google Drive, OneDrive and S3 accounts that are not read-only.",
                     "Links gibt es mit Konten bei Dropbox, Google Drive, OneDrive und S3, die nicht schreibgeschützt sind.")
        case .chooseBucket:
            return t("Pick the S3 bucket the copies go to. You only do this once.",
                     "Wähle den S3-Bucket, in den die Kopien gehen. Das machst du nur einmal.")
        }
    }

    /// nil when there is nothing to press.
    func setupButton(_ setup: LuskoShareSetup) -> String? {
        switch setup {
        case .ready, .cannotRun: return nil
        case .cloudMountOff: return t("Turn On Cloud Mount", "„Cloud-Laufwerke“ aktivieren")
        case .noAccount, .noneCanShare: return t("Add an Account…", "Konto hinzufügen…")
        case .chooseBucket: return t("Choose Bucket…", "Bucket wählen…")
        }
    }

    // MARK: The Finder menu item while the tool is off

    var offTitle: String { t("Share Files is turned off", "„Dateien teilen“ ist ausgeschaltet") }
    func offDetail(canShare: Bool) -> String {
        let what = t("It uploads a copy to your own cloud over the network and puts the link on the clipboard. Anyone with the link can open the copy.",
                     "Damit wird eine Kopie über das Netzwerk in deine eigene Cloud geladen und der Link in die Zwischenablage gelegt. Jeder mit dem Link kann die Kopie öffnen.")
        return canShare ? what : what + "\n\n" + t("You will need a Dropbox, Google Drive, OneDrive or S3 account in Cloud Mount.",
                                                   "Du brauchst dafür ein Dropbox-, Google-Drive-, OneDrive- oder S3-Konto in „Cloud-Laufwerke“.")
    }
    var offButton: String { t("Turn On", "Aktivieren") }
    var notNow: String { t("Not Now", "Nicht jetzt") }

    /// The Shelf's button and menu item.
    var shelfItem: String { t("Get a Link", "Link erstellen") }
    var shelfHelp: String {
        t("Upload a copy to your own cloud and get a link", "Kopie in deine eigene Cloud laden und Link bekommen")
    }
}

// MARK: - The settings page

extension LuskoShareStrings {
    var whereHeader: String { t("Where copies go", "Wohin die Kopien gehen") }
    var account: String { t("Account", "Konto") }
    var bucket: String { t("Bucket", "Bucket") }
    var pickBucket: String { t("Choose…", "Wählen…") }
    var loadingBuckets: String { t("Loading…", "Wird geladen…") }
    var noBuckets: String { t("This account has no buckets.", "Dieses Konto hat keine Buckets.") }
    var tryAgain: String { t("Try Again", "Erneut versuchen") }
    var whereFooter: String {
        t("Copies go over the network to the folder “Lusko Shared” in your own cloud. Anyone with the link can open them.",
          "Die Kopien gehen über das Netzwerk in den Ordner „Lusko Shared“ in deiner eigenen Cloud. Jeder mit dem Link kann sie öffnen.")
    }

    var newHeader: String { t("New links", "Neue Links") }
    var linksEnd: String { t("Links last", "Links gelten") }
    var s3Limit: String { t("Links from S3 storage last 7 days at most.", "Links aus S3-Speicher gelten höchstens 7 Tage.") }
    var several: String { t("Several files or a folder", "Mehrere Dateien oder ein Ordner") }
    var asFolder: String { t("As a folder", "Als Ordner") }
    var asZip: String { t("As a zip", "Als Zip") }
    var s3Zip: String {
        t("Always a zip: an S3 link opens one file.", "Immer als Zip: Ein S3-Link öffnet nur eine Datei.")
    }
    var shortLinks: String { t("Short links", "Kurzlinks") }
    func shortLinksDetail(_ host: String) -> String {
        t("The cloud link is stored on \(host) until the share ends or you stop it.",
          "Der Cloud-Link wird auf \(host) gespeichert, bis die Freigabe endet oder du sie beendest.")
    }
    var newFooter: String {
        t("When a link ends, Lusko deletes the uploaded copy. If Lusko is not running then, it does so the next time it opens.",
          "Wenn ein Link endet, löscht Lusko die hochgeladene Kopie. Läuft Lusko dann nicht, passiert das beim nächsten Öffnen.")
    }

    var waysHeader: String { t("Ways to share", "So teilst du") }
    var wayIcon: String { t("Drop files on the menu bar icon", "Dateien auf das Symbol in der Menüleiste ziehen") }
    var wayShelf: String { t("Click the link button in the Shelf", "In der Ablage auf den Link-Knopf klicken") }
    var wayFinder: String {
        t("Right-click files in Finder and choose Share a Link with Lusko, under Services",
          "Dateien im Finder rechtsklicken und unter „Dienste“ „Link mit Lusko teilen“ wählen")
    }

    var nowHeader: String { t("Shared now", "Gerade geteilt") }
    var nothingShared: String { t("Nothing is shared right now.", "Gerade wird nichts geteilt.") }
    var nowFooter: String {
        t("Stop Sharing deletes the uploaded copy, never your original. Dropbox and OneDrive keep deleted files for a while, so the copy can still be restored there.",
          "„Freigabe beenden“ löscht die hochgeladene Kopie, nie dein Original. Dropbox und OneDrive bewahren gelöschte Dateien eine Weile auf, dort lässt sich die Kopie noch wiederherstellen.")
    }
}

// MARK: - The question before a share from Finder's menu

extension LuskoShareStrings {
    func askTitle(count: Int, isFolder: Bool) -> String {
        if count > 1 { return t("Share these \(count) items?", "Diese \(count) Objekte teilen?") }
        return isFolder ? t("Share this folder?", "Diesen Ordner teilen?") : t("Share this file?", "Diese Datei teilen?")
    }
    var askDetail: String {
        t("Lusko uploads a copy to your cloud and copies the link. Anyone with the link can open it.",
          "Lusko lädt eine Kopie in deine Cloud und kopiert den Link. Jeder mit dem Link kann sie öffnen.")
    }
    var askWholeFolder: String { t("Folder, with everything in it", "Ordner mit gesamtem Inhalt") }
    /// Beside the Share button, where it is seen however long the list is.
    func askCount(_ count: Int) -> String {
        count == 1 ? t("1 item", "1 Objekt") : t("\(count) items", "\(count) Objekte")
    }
    /// Lusko cannot tell which app asked, so it says how to tell.
    var askNotYou: String {
        t("Another app can ask for this too. If you did not choose “Share a Link with Lusko”, click Cancel.",
          "Auch eine andere App kann das anfragen. Wenn du nicht „Link mit Lusko teilen“ gewählt hast, klicke auf „Abbrechen“.")
    }
    var askTurnedAway: String {
        t("Another request came in while this was open and was turned away.",
          "Währenddessen kam eine weitere Anfrage und wurde abgelehnt.")
    }
    var askCancel: String { t("Cancel", "Abbrechen") }
}
