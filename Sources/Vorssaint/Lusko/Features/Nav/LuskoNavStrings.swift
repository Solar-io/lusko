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
            includesSourceFormat: "Includes source code from %@")
        case .ptBR: return LuskoNavStrings(
            additionalApps: "Aplicativos adicionais", moreToAddFormat: "Mais %d para adicionar",
            includesSourceFormat: "Inclui código-fonte do %@")
        case .ru: return LuskoNavStrings(
            additionalApps: "Дополнительные приложения", moreToAddFormat: "Можно добавить ещё: %d",
            includesSourceFormat: "Включает исходный код %@")
        case .es: return LuskoNavStrings(
            additionalApps: "Aplicaciones adicionales", moreToAddFormat: "%d más para añadir",
            includesSourceFormat: "Incluye código fuente de %@")
        case .de: return LuskoNavStrings(
            additionalApps: "Weitere Apps", moreToAddFormat: "Noch %d zum Hinzufügen",
            includesSourceFormat: "Enthält Quellcode von %@")
        case .fr: return LuskoNavStrings(
            additionalApps: "Applications supplémentaires", moreToAddFormat: "Encore %d à ajouter",
            includesSourceFormat: "Inclut du code source de %@")
        case .it: return LuskoNavStrings(
            additionalApps: "App aggiuntive", moreToAddFormat: "Ancora %d da aggiungere",
            includesSourceFormat: "Include codice sorgente di %@")
        case .ja: return LuskoNavStrings(
            additionalApps: "追加のアプリ", moreToAddFormat: "あと %d 件追加できます",
            includesSourceFormat: "%@ のソースコードを含みます")
        case .ko: return LuskoNavStrings(
            additionalApps: "추가 앱", moreToAddFormat: "%d개 더 추가할 수 있음",
            includesSourceFormat: "%@의 소스 코드 포함")
        case .uk: return LuskoNavStrings(
            additionalApps: "Додаткові програми", moreToAddFormat: "Можна додати ще: %d",
            includesSourceFormat: "Містить вихідний код %@")
        case .zhHans: return LuskoNavStrings(
            additionalApps: "更多 App", moreToAddFormat: "还可添加 %d 个",
            includesSourceFormat: "包含来自 %@ 的源代码")
        case .zhTW: return LuskoNavStrings(
            additionalApps: "更多 App", moreToAddFormat: "還可加入 %d 個",
            includesSourceFormat: "包含來自 %@ 的原始碼")
        case .zhHK: return LuskoNavStrings(
            additionalApps: "更多 App", moreToAddFormat: "還可加入 %d 個",
            includesSourceFormat: "包含來自 %@ 的原始碼")
        }
    }
}
