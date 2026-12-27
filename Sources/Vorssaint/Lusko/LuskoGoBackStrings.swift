// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The go back question, in every language the app speaks: it can be the first thing a person sees after Lusko died. TEST-LINKED.

import Foundation

enum LuskoGoBackStrings {
    /// Why the question is asked: from Settings, with Option held at launch, or because the last start did not finish.
    enum Reason: CaseIterable { case settings, optionKey, failedStart }

    struct Offer: Equatable {
        let title, body, accept, decline: String
    }

    private struct Words {
        /// The locale the date is written in.
        let locale: String
        /// `%V` is the version and build.
        let title, failedTitle: String
        /// `%D` is the date of the backup.
        let restarts, offered, lost: String
        let accept, open, cancel: String
    }

    static func offer(_ reason: Reason, version: String, build: Int, date: Date, language: AppLanguage) -> Offer {
        let words = words(language)
        let saved = "\(version) (build \(build))"
        let day = DateFormatter()
        day.locale = Locale(identifier: words.locale)
        day.setLocalizedDateFormatFromTemplate("d MMMM HH:mm")
        let first = (reason == .failedStart ? words.offered : words.restarts)
            .replacingOccurrences(of: "%V", with: saved)
            .replacingOccurrences(of: "%D", with: day.string(from: date))
        return Offer(title: reason == .failedStart ? words.failedTitle : words.title.replacingOccurrences(of: "%V", with: saved),
                     body: first + (["ja", "zh-Hans", "zh-Hant-TW", "zh-Hant-HK"].contains(words.locale) ? "" : " ") + words.lost,
                     accept: words.accept,
                     // At launch the other button does not cancel anything: it starts Lusko.
                     decline: reason == .settings ? words.cancel : words.open)
    }

    private static func words(_ language: AppLanguage) -> Words {
        switch language {
        case .enUS:
            return Words(locale: "en_GB", title: "Go back to Lusko %V?", failedTitle: "Lusko didn’t start properly",
                         restarts: "Lusko will restart as it was on %D.", offered: "You can go back to Lusko %V, as it was on %D.",
                         lost: "Anything you entered or changed in Lusko since then will be lost. Recordings, saved passwords and downloaded models stay as they are now.",
                         accept: "Go back", open: "Open Lusko", cancel: "Cancel")
        case .ptBR:
            return Words(locale: "pt-BR", title: "Voltar para o Lusko %V?", failedTitle: "O Lusko não iniciou corretamente",
                         restarts: "O Lusko vai reiniciar como estava em %D.", offered: "Você pode voltar para o Lusko %V, como estava em %D.",
                         lost: "Tudo o que você digitou ou alterou no Lusko desde então será perdido. Gravações, senhas salvas e modelos baixados ficam como estão agora.",
                         accept: "Voltar", open: "Abrir o Lusko", cancel: "Cancelar")
        case .ru:
            return Words(locale: "ru", title: "Вернуться к Lusko %V?", failedTitle: "Lusko запустился неправильно",
                         restarts: "Lusko перезапустится в том виде, в каком был %D.", offered: "Можно вернуться к Lusko %V в том виде, в каком он был %D.",
                         lost: "Всё, что вы ввели или изменили в Lusko с того времени, будет потеряно. Записи, сохранённые пароли и загруженные модели останутся как сейчас.",
                         accept: "Вернуться", open: "Открыть Lusko", cancel: "Отмена")
        case .es:
            return Words(locale: "es", title: "¿Volver a Lusko %V?", failedTitle: "Lusko no se inició correctamente",
                         restarts: "Lusko se reiniciará tal como estaba el %D.", offered: "Puedes volver a Lusko %V, tal como estaba el %D.",
                         lost: "Se perderá todo lo que hayas escrito o cambiado en Lusko desde entonces. Las grabaciones, las contraseñas guardadas y los modelos descargados se quedan como están ahora.",
                         accept: "Volver", open: "Abrir Lusko", cancel: "Cancelar")
        case .de:
            return Words(locale: "de", title: "Zu Lusko %V zurückkehren?", failedTitle: "Lusko wurde nicht richtig gestartet",
                         restarts: "Lusko startet neu, mit dem Stand vom %D.", offered: "Du kannst zu Lusko %V zurückkehren, mit dem Stand vom %D.",
                         lost: "Alles, was du seitdem in Lusko eingegeben oder geändert hast, geht verloren. Aufnahmen, gespeicherte Passwörter und geladene Modelle bleiben, wie sie jetzt sind.",
                         accept: "Zurückkehren", open: "Lusko öffnen", cancel: "Abbrechen")
        case .fr:
            return Words(locale: "fr", title: "Revenir à Lusko %V ?", failedTitle: "Lusko n’a pas démarré correctement",
                         restarts: "Lusko redémarrera tel qu’il était le %D.", offered: "Vous pouvez revenir à Lusko %V, tel qu’il était le %D.",
                         lost: "Tout ce que vous avez saisi ou modifié dans Lusko depuis sera perdu. Les enregistrements, les mots de passe enregistrés et les modèles téléchargés restent tels qu’ils sont.",
                         accept: "Revenir", open: "Ouvrir Lusko", cancel: "Annuler")
        case .it:
            return Words(locale: "it", title: "Tornare a Lusko %V?", failedTitle: "Lusko non si è avviato correttamente",
                         restarts: "Lusko si riavvierà com’era il %D.", offered: "Puoi tornare a Lusko %V, com’era il %D.",
                         lost: "Tutto ciò che hai inserito o modificato in Lusko da allora andrà perso. Registrazioni, password salvate e modelli scaricati restano come sono ora.",
                         accept: "Torna indietro", open: "Apri Lusko", cancel: "Annulla")
        case .ja:
            return Words(locale: "ja", title: "Lusko %Vに戻しますか？", failedTitle: "Luskoは正しく起動しませんでした",
                         restarts: "Luskoは%D時点の状態で再起動します。", offered: "%D時点のLusko %Vに戻すことができます。",
                         lost: "それ以降にLuskoで入力または変更した内容は失われます。録画・録音、保存したパスワード、ダウンロードしたモデルは現在のままです。",
                         accept: "戻す", open: "Luskoを開く", cancel: "キャンセル")
        case .ko:
            return Words(locale: "ko", title: "Lusko %V(으)로 되돌릴까요?", failedTitle: "Lusko가 제대로 시작되지 않았습니다",
                         restarts: "Lusko가 %D 당시 상태로 다시 시작됩니다.", offered: "%D 당시의 Lusko %V(으)로 되돌릴 수 있습니다.",
                         lost: "그 이후에 Lusko에서 입력하거나 변경한 내용은 사라집니다. 녹화물, 저장된 암호, 다운로드한 모델은 지금 그대로 유지됩니다.",
                         accept: "되돌리기", open: "Lusko 열기", cancel: "취소")
        case .uk:
            return Words(locale: "uk", title: "Повернутися до Lusko %V?", failedTitle: "Lusko запустився неправильно",
                         restarts: "Lusko перезапуститься в тому вигляді, в якому був %D.", offered: "Можна повернутися до Lusko %V у тому вигляді, в якому він був %D.",
                         lost: "Усе, що ви ввели чи змінили в Lusko відтоді, буде втрачено. Записи, збережені паролі та завантажені моделі залишаться як зараз.",
                         accept: "Повернутися", open: "Відкрити Lusko", cancel: "Скасувати")
        case .zhHans:
            return Words(locale: "zh-Hans", title: "要退回到 Lusko %V 吗？", failedTitle: "Lusko 未能正常启动",
                         restarts: "Lusko 将重新启动，并恢复到 %D 时的状态。", offered: "你可以退回到 Lusko %V，即 %D 时的状态。",
                         lost: "此后你在 Lusko 中输入或更改的任何内容都将丢失。录制内容、已存储的密码和已下载的模型保持现状。",
                         accept: "退回", open: "打开 Lusko", cancel: "取消")
        case .zhTW:
            return Words(locale: "zh-Hant-TW", title: "要退回 Lusko %V 嗎？", failedTitle: "Lusko 未能正常啟動",
                         restarts: "Lusko 將重新啟動，並回到 %D 時的狀態。", offered: "你可以退回 Lusko %V，即 %D 時的狀態。",
                         lost: "之後你在 Lusko 中輸入或更改的任何內容都會遺失。錄製內容、已儲存的密碼和已下載的模型維持現狀。",
                         accept: "退回", open: "打開 Lusko", cancel: "取消")
        case .zhHK:
            return Words(locale: "zh-Hant-HK", title: "要返回 Lusko %V 嗎？", failedTitle: "Lusko 未能正常啟動",
                         restarts: "Lusko 將重新啟動，並回復至 %D 時的狀態。", offered: "你可以返回 Lusko %V，即 %D 時的狀態。",
                         lost: "其後你在 Lusko 中輸入或更改的任何內容都會遺失。錄製內容、已儲存的密碼和已下載的模型維持現狀。",
                         accept: "返回", open: "打開 Lusko", cancel: "取消")
        }
    }
}
