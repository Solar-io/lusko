// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Words for the Apple Shortcuts rows in the Command Bar, in every language the app speaks. The names
// follow what macOS itself calls the Shortcuts app in each one. TEST-LINKED.

struct LuskoAppleShortcutsStrings {
    /// The label under a row.
    let kind: String
    /// The category chip and the source switch in Settings.
    let category: String
    let failedFormat: String

    static func current(_ language: AppLanguage) -> LuskoAppleShortcutsStrings {
        switch language {
        case .enUS:
            return LuskoAppleShortcutsStrings(kind: "Shortcut", category: "Apple Shortcuts",
                failedFormat: "Couldn’t run the shortcut “%@”")
        case .ptBR:
            return LuskoAppleShortcutsStrings(kind: "Atalho", category: "Atalhos da Apple",
                failedFormat: "Não foi possível executar o atalho “%@”")
        case .ru:
            return LuskoAppleShortcutsStrings(kind: "Быстрая команда", category: "Быстрые команды Apple",
                failedFormat: "Не удалось выполнить быструю команду «%@»")
        case .es:
            return LuskoAppleShortcutsStrings(kind: "Atajo", category: "Atajos de Apple",
                failedFormat: "No se pudo ejecutar el atajo “%@”")
        case .de:
            return LuskoAppleShortcutsStrings(kind: "Kurzbefehl", category: "Apple-Kurzbefehle",
                failedFormat: "Kurzbefehl „%@“ konnte nicht ausgeführt werden")
        case .fr:
            return LuskoAppleShortcutsStrings(kind: "Raccourci", category: "Raccourcis Apple",
                failedFormat: "Impossible d’exécuter le raccourci « %@ »")
        case .it:
            return LuskoAppleShortcutsStrings(kind: "Comando rapido", category: "Comandi Rapidi di Apple",
                failedFormat: "Impossibile eseguire il comando rapido “%@”")
        case .ja:
            return LuskoAppleShortcutsStrings(kind: "ショートカット", category: "Appleショートカット",
                failedFormat: "ショートカット「%@」を実行できませんでした")
        case .ko:
            return LuskoAppleShortcutsStrings(kind: "단축어", category: "Apple 단축어",
                failedFormat: "“%@” 단축어를 실행할 수 없습니다")
        case .uk:
            return LuskoAppleShortcutsStrings(kind: "Швидка команда", category: "Швидкі команди Apple",
                failedFormat: "Не вдалося виконати швидку команду «%@»")
        case .zhHans:
            return LuskoAppleShortcutsStrings(kind: "快捷指令", category: "Apple 快捷指令",
                failedFormat: "无法运行快捷指令“%@”")
        case .zhTW:
            return LuskoAppleShortcutsStrings(kind: "捷徑", category: "Apple 捷徑",
                failedFormat: "無法執行捷徑「%@」")
        case .zhHK:
            return LuskoAppleShortcutsStrings(kind: "捷徑", category: "Apple 捷徑",
                failedFormat: "無法執行捷徑「%@」")
        }
    }
}
