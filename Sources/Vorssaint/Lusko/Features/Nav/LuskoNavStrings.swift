// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The words of the sidebar foot and the About line, in every language the app
// speaks: the Additional applications card (its name, which is also the page
// title and the search entry, and how many are left to add) and the credit in
// the legal line under About. TEST-LINKED: compiled into the unit-test
// binary, which checks that each language fills every string.

import Foundation

struct LuskoNavStrings {
    /// The sidebar card, the page it opens and that page's search entry.
    let additionalApps: String
    /// Under the card's name: how many are left to add. One `%d`, worded so
    /// that no language needs a plural form for it.
    let moreToAddFormat: String
    /// The credit in the About line (solar.io's wording, 2026-12-12). One `%@`, the upstream project's name.
    let includesSourceFormat: String
    /// About's button for the licence texts, and the Fan Control card's retry.
    let licenses: String
    let tryAgain: String
    /// The Fan Control card's words for a helper macOS allows but that does not work.
    let fanHelperNotWorking: String

    func moreToAdd(_ count: Int) -> String {
        String(format: moreToAddFormat, count)
    }

    func includesSource(from project: String) -> String {
        String(format: includesSourceFormat, project)
    }
}

extension FeatureStrings {
    static func luskoNav(_ language: AppLanguage) -> LuskoNavStrings {
        switch language {
        case .enUS: return LuskoNavStrings(
            additionalApps: "Additional applications", moreToAddFormat: "%d more you can add",
            includesSourceFormat: "Includes source code from %@",
            licenses: "Licenses", tryAgain: "Try Again",
            fanHelperNotWorking: "The fan helper is allowed in Login Items but is not working. Press Try Again.")
        case .ptBR: return LuskoNavStrings(
            additionalApps: "Aplicativos adicionais", moreToAddFormat: "Mais %d para adicionar",
            includesSourceFormat: "Inclui código-fonte do %@",
            licenses: "Licenças", tryAgain: "Tentar novamente",
            fanHelperNotWorking: "O auxiliar de ventoinhas está permitido em Itens de Início, mas não está funcionando. Clique em Tentar novamente.")
        case .ru: return LuskoNavStrings(
            additionalApps: "Дополнительные приложения", moreToAddFormat: "Можно добавить ещё: %d",
            includesSourceFormat: "Включает исходный код %@",
            licenses: "Лицензии", tryAgain: "Повторить",
            fanHelperNotWorking: "Помощник вентиляторов разрешён в объектах входа, но не работает. Нажмите «Повторить».")
        case .es: return LuskoNavStrings(
            additionalApps: "Aplicaciones adicionales", moreToAddFormat: "%d más para añadir",
            includesSourceFormat: "Incluye código fuente de %@",
            licenses: "Licencias", tryAgain: "Reintentar",
            fanHelperNotWorking: "El asistente de ventiladores está permitido en Ítems de inicio, pero no funciona. Pulsa Reintentar.")
        case .de: return LuskoNavStrings(
            additionalApps: "Weitere Apps", moreToAddFormat: "Noch %d zum Hinzufügen",
            includesSourceFormat: "Enthält Quellcode von %@",
            licenses: "Lizenzen", tryAgain: "Erneut versuchen",
            fanHelperNotWorking: "Der Lüfter-Helfer ist in den Anmeldeobjekten erlaubt, funktioniert aber nicht. Klicke auf „Erneut versuchen“.")
        case .fr: return LuskoNavStrings(
            additionalApps: "Applications supplémentaires", moreToAddFormat: "Encore %d à ajouter",
            includesSourceFormat: "Inclut du code source de %@",
            licenses: "Licences", tryAgain: "Réessayer",
            fanHelperNotWorking: "L’assistant des ventilateurs est autorisé dans Ouverture, mais ne fonctionne pas. Cliquez sur Réessayer.")
        case .it: return LuskoNavStrings(
            additionalApps: "App aggiuntive", moreToAddFormat: "Ancora %d da aggiungere",
            includesSourceFormat: "Include codice sorgente di %@",
            licenses: "Licenze", tryAgain: "Riprova",
            fanHelperNotWorking: "L’helper delle ventole è consentito in Elementi login, ma non funziona. Fai clic su Riprova.")
        case .ja: return LuskoNavStrings(
            additionalApps: "追加のアプリ", moreToAddFormat: "あと %d 件追加できます",
            includesSourceFormat: "%@ のソースコードを含みます",
            licenses: "ライセンス", tryAgain: "再試行",
            fanHelperNotWorking: "ファンのヘルパーはログイン項目で許可されていますが、動作していません。「再試行」を押してください。")
        case .ko: return LuskoNavStrings(
            additionalApps: "추가 앱", moreToAddFormat: "%d개 더 추가할 수 있음",
            includesSourceFormat: "%@의 소스 코드 포함",
            licenses: "라이선스", tryAgain: "다시 시도",
            fanHelperNotWorking: "팬 도우미가 로그인 항목에서 허용되었지만 작동하지 않습니다. ‘다시 시도’를 누르세요.")
        case .uk: return LuskoNavStrings(
            additionalApps: "Додаткові програми", moreToAddFormat: "Можна додати ще: %d",
            includesSourceFormat: "Містить вихідний код %@",
            licenses: "Ліцензії", tryAgain: "Повторити",
            fanHelperNotWorking: "Помічника вентиляторів дозволено в елементах входу, але він не працює. Натисніть «Повторити».")
        case .zhHans: return LuskoNavStrings(
            additionalApps: "更多 App", moreToAddFormat: "还可添加 %d 个",
            includesSourceFormat: "包含来自 %@ 的源代码",
            licenses: "许可证", tryAgain: "重试",
            fanHelperNotWorking: "风扇辅助程序已在“登录项”中获准，但无法运行。请点按“重试”。")
        case .zhTW: return LuskoNavStrings(
            additionalApps: "更多 App", moreToAddFormat: "還可加入 %d 個",
            includesSourceFormat: "包含來自 %@ 的原始碼",
            licenses: "授權條款", tryAgain: "再試一次",
            fanHelperNotWorking: "風扇輔助程式已在「登入項目」中獲准，但無法運作。請按「再試一次」。")
        case .zhHK: return LuskoNavStrings(
            additionalApps: "更多 App", moreToAddFormat: "還可加入 %d 個",
            includesSourceFormat: "包含來自 %@ 的原始碼",
            licenses: "授權條款", tryAgain: "再試一次",
            fanHelperNotWorking: "風扇輔助程式已在「登入項目」中獲准，但無法運作。請按「再試一次」。")
        }
    }
}
