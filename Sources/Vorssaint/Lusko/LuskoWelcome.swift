// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// What the welcome screen says about tools that ship uninstalled, so a new person learns they exist. TEST-LINKED.

enum LuskoWelcome {
    struct Highlight: Identifiable {
        let id: String
        let symbolName: String
        let title: String
        let text: String
    }

    static var highlights: [Highlight] { highlights(LuskoLocale.language) }

    static func highlights(_ language: AppLanguage) -> [Highlight] {
        let words = texts[language]!
        return [(LuskoRulesFeature.descriptor, words.filer), (LuskoNoticedFeature.descriptor, words.noticed)]
            .map { descriptor, text in
                Highlight(id: descriptor.id, symbolName: descriptor.symbolName,
                          title: LuskoLocale.featureTitle(descriptor, language: language),
                          // Chinese and Japanese sentences are not spaced apart.
                          text: text + ([.ja, .zhHans, .zhTW, .zhHK].contains(language) ? "" : " ") + words.add)
            }
    }

    static let noticedTitles: [AppLanguage: String] = [
        .enUS: "Lusko noticed",
        .ptBR: "O Lusko notou",
        .ru: "Lusko заметил",
        .es: "Lusko lo ha notado",
        .de: "Lusko ist aufgefallen",
        .fr: "Lusko a remarqué",
        .it: "Lusko ha notato",
        .ja: "Luskoの気づき",
        .ko: "Lusko의 발견",
        .uk: "Lusko помітив",
        .zhHans: "Lusko 发现",
        .zhTW: "Lusko 發現",
        .zhHK: "Lusko 發現",
    ]

    private static let texts: [AppLanguage: (filer: String, noticed: String, add: String)] = [
        .enUS: (filer: "Sorts and renames files in folders you choose. You approve each move, and it can be undone.",
               noticed: "Offers a snippet or a move rule for what you keep doing. Nothing is watched until you turn it on.",
               add: "Add it two steps from here, or later under Features in Settings."),
        .ptBR: (filer: "Organiza e renomeia arquivos nas pastas que você escolher. Você aprova cada movimentação, e ela pode ser desfeita.",
               noticed: "Sugere um trecho de texto ou uma regra de movimentação para o que você vive fazendo. Nada é observado até você ativar.",
               add: "Adicione daqui a duas etapas ou depois em Recursos, nos Ajustes."),
        .ru: (filer: "Сортирует и переименовывает файлы в выбранных вами папках. Каждое перемещение вы подтверждаете, и его можно отменить.",
               noticed: "Предлагает текстовый фрагмент или правило перемещения для того, что вы делаете раз за разом. Пока вы это не включите, ничего не отслеживается.",
               add: "Добавить можно через два шага или позже в разделе «Функции» в настройках."),
        .es: (filer: "Ordena y renombra archivos en las carpetas que elijas. Tú apruebas cada movimiento y se puede deshacer.",
               noticed: "Propone un fragmento de texto o una regla para mover archivos según lo que repites. No se observa nada hasta que lo actives.",
               add: "Añádelo dentro de dos pasos o más tarde en Funciones, en Ajustes."),
        .de: (filer: "Sortiert und benennt Dateien in Ordnern um, die du auswählst. Du genehmigst jede Verschiebung, und sie lässt sich rückgängig machen.",
               noticed: "Schlägt einen Textbaustein oder eine Verschieberegel vor für das, was du immer wieder tust. Nichts wird beobachtet, bis du es einschaltest.",
               add: "Füge es in zwei Schritten hinzu oder später unter Funktionen in den Einstellungen."),
        .fr: (filer: "Trie et renomme les fichiers des dossiers que vous choisissez. Vous approuvez chaque déplacement, et il peut être annulé.",
               noticed: "Propose un extrait de texte ou une règle de déplacement pour ce que vous faites souvent. Rien n’est observé tant que vous ne l’activez pas.",
               add: "Ajoutez-le dans deux étapes, ou plus tard sous Fonctions dans les Réglages."),
        .it: (filer: "Ordina e rinomina i file nelle cartelle che scegli. Approvi ogni spostamento, e si può annullare.",
               noticed: "Propone un frammento di testo o una regola di spostamento per ciò che fai di continuo. Nulla viene osservato finché non lo attivi.",
               add: "Aggiungilo tra due passaggi o più tardi in Funzioni, nelle Impostazioni."),
        .ja: (filer: "選んだフォルダのファイルを整理して名前を変更します。移動は毎回承認制で、取り消せます。",
               noticed: "繰り返している操作に合わせて、定型文や移動ルールを提案します。オンにするまで何も監視しません。",
               add: "2つ先のステップで追加するか、後で設定の「機能」から追加できます。"),
        .ko: (filer: "선택한 폴더의 파일을 정리하고 이름을 바꿉니다. 모든 이동은 직접 승인하며 되돌릴 수 있습니다.",
               noticed: "반복하는 작업에 맞춰 텍스트 조각이나 이동 규칙을 제안합니다. 켜기 전에는 아무것도 지켜보지 않습니다.",
               add: "두 단계 뒤에서 추가하거나 나중에 설정의 ‘기능’에서 추가하세요."),
        .uk: (filer: "Сортує та перейменовує файли у вибраних вами папках. Кожне переміщення ви підтверджуєте, і його можна скасувати.",
               noticed: "Пропонує текстовий фрагмент або правило переміщення для того, що ви робите знову й знову. Поки ви це не ввімкнете, ніщо не відстежується.",
               add: "Додати можна через два кроки або пізніше в розділі «Функції» в параметрах."),
        .zhHans: (filer: "在你选择的文件夹中整理并重命名文件。每次移动都需你批准，并且可以撤销。",
               noticed: "针对你经常重复的操作，建议文本片段或移动规则。开启之前不会观察任何内容。",
               add: "可在两步之后添加，或稍后在设置的“功能”中添加。"),
        .zhTW: (filer: "在你選擇的資料夾中整理並重新命名檔案。每次移動都需你核准，而且可以復原。",
               noticed: "針對你經常重複的操作，建議文字片段或搬移規則。開啟之前不會觀察任何內容。",
               add: "可在兩步之後加入，或稍後在設定的「功能」中加入。"),
        .zhHK: (filer: "在你選擇的資料夾中整理並重新命名檔案。每次移動均需你批准，並可還原。",
               noticed: "針對你經常重複的操作，建議文字片段或移動規則。開啟前不會觀察任何內容。",
               add: "可在兩步之後加入，或稍後在設定的「功能」中加入。"),
    ]
}
