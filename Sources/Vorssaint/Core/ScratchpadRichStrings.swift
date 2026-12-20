// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

// LUSKO: translations for the Scratchpad rich-text strings. English lives as
// the `var` defaults on `ScratchpadFeatureStrings`; each other language
// overwrites them here.
struct ScratchpadRichTranslation {
    let textFormatTitle: String
    let textFormatRich: String
    let textFormatMarkdown: String
    let textFormatCaption: String
    let markUnderline: String
    let markTask: String
    let markTextColor: String
    let markHighlight: String
    let markClearFormatting: String
    let colorDefault: String
    let highlightNone: String
    /// Red, orange, yellow, green, blue, purple, pink, gray.
    let colors: [String]
    let copyAsMarkdown: String
    let linkTitle: String
    let linkPrompt: String
    let linkRemove: String
    let exportRTF: String
    let exportMarkdown: String
    let exportPlain: String

    static let colorKeys = ["red", "orange", "yellow", "green", "blue", "purple", "pink", "gray"]
}

extension ScratchpadFeatureStrings {
    func applyingRich(_ t: ScratchpadRichTranslation?) -> ScratchpadFeatureStrings {
        guard let t else { return self }
        var s = self
        s.textFormatTitle = t.textFormatTitle
        s.textFormatRich = t.textFormatRich
        s.textFormatMarkdown = t.textFormatMarkdown
        s.textFormatCaption = t.textFormatCaption
        s.markUnderline = t.markUnderline
        s.markTask = t.markTask
        s.markTextColor = t.markTextColor
        s.markHighlight = t.markHighlight
        s.markClearFormatting = t.markClearFormatting
        s.colorDefault = t.colorDefault
        s.highlightNone = t.highlightNone
        s.colorNames = Dictionary(uniqueKeysWithValues: zip(ScratchpadRichTranslation.colorKeys, t.colors))
        s.copyAsMarkdown = t.copyAsMarkdown
        s.linkTitle = t.linkTitle
        s.linkPrompt = t.linkPrompt
        s.linkRemove = t.linkRemove
        s.exportRTF = t.exportRTF
        s.exportMarkdown = t.exportMarkdown
        s.exportPlain = t.exportPlain
        return s
    }
}

extension ScratchpadRichTranslation {
    static func forLanguage(_ language: AppLanguage) -> ScratchpadRichTranslation? {
        switch language {
        case .enUS: return nil
        case .ptBR: return .ptBR
        case .ru: return .ru
        case .es: return .es
        case .de: return .de
        case .fr: return .fr
        case .it: return .it
        case .ja: return .ja
        case .ko: return .ko
        case .zhHans: return .zhHans
        case .zhTW: return .zhTW
        case .zhHK: return .zhHK
        case .uk: return .uk
        }
    }

    static let ptBR = ScratchpadRichTranslation(
        textFormatTitle: "Formato do texto",
        textFormatRich: "Texto formatado",
        textFormatMarkdown: "Markdown",
        textFormatCaption: "O texto formatado mantém cores e realces. Editar uma nota em Markdown mantém as palavras, mas remove esses estilos.",
        markUnderline: "Sublinhado",
        markTask: "Lista de tarefas",
        markTextColor: "Cor do texto",
        markHighlight: "Realce",
        markClearFormatting: "Limpar formatação",
        colorDefault: "Padrão",
        highlightNone: "Nenhum",
        colors: ["Vermelho", "Laranja", "Amarelo", "Verde", "Azul", "Roxo", "Rosa", "Cinza"],
        copyAsMarkdown: "Copiar como Markdown",
        linkTitle: "Link",
        linkPrompt: "Endereço da web",
        linkRemove: "Remover link",
        exportRTF: "Texto formatado (.rtf)",
        exportMarkdown: "Markdown (.md)",
        exportPlain: "Texto simples (.txt)"
    )

    static let ru = ScratchpadRichTranslation(
        textFormatTitle: "Формат текста",
        textFormatRich: "Форматированный текст",
        textFormatMarkdown: "Markdown",
        textFormatCaption: "Форматированный текст сохраняет цвета и выделение. При правке заметки в Markdown слова останутся, а эти стили пропадут.",
        markUnderline: "Подчёркнутый",
        markTask: "Список задач",
        markTextColor: "Цвет текста",
        markHighlight: "Выделение",
        markClearFormatting: "Очистить форматирование",
        colorDefault: "По умолчанию",
        highlightNone: "Нет",
        colors: ["Красный", "Оранжевый", "Жёлтый", "Зелёный", "Синий", "Фиолетовый", "Розовый", "Серый"],
        copyAsMarkdown: "Скопировать как Markdown",
        linkTitle: "Ссылка",
        linkPrompt: "Веб-адрес",
        linkRemove: "Удалить ссылку",
        exportRTF: "Форматированный текст (.rtf)",
        exportMarkdown: "Markdown (.md)",
        exportPlain: "Простой текст (.txt)"
    )

    static let es = ScratchpadRichTranslation(
        textFormatTitle: "Formato del texto",
        textFormatRich: "Texto enriquecido",
        textFormatMarkdown: "Markdown",
        textFormatCaption: "El texto enriquecido conserva colores y resaltados. Editar una nota en Markdown conserva las palabras, pero quita esos estilos.",
        markUnderline: "Subrayado",
        markTask: "Lista de tareas",
        markTextColor: "Color del texto",
        markHighlight: "Resaltado",
        markClearFormatting: "Borrar formato",
        colorDefault: "Predeterminado",
        highlightNone: "Ninguno",
        colors: ["Rojo", "Naranja", "Amarillo", "Verde", "Azul", "Morado", "Rosa", "Gris"],
        copyAsMarkdown: "Copiar como Markdown",
        linkTitle: "Enlace",
        linkPrompt: "Dirección web",
        linkRemove: "Quitar enlace",
        exportRTF: "Texto enriquecido (.rtf)",
        exportMarkdown: "Markdown (.md)",
        exportPlain: "Texto sin formato (.txt)"
    )

    static let de = ScratchpadRichTranslation(
        textFormatTitle: "Textformat",
        textFormatRich: "Formatierter Text",
        textFormatMarkdown: "Markdown",
        textFormatCaption: "Formatierter Text behält Farben und Markierungen. Wird eine Notiz in Markdown bearbeitet, bleiben die Wörter erhalten, diese Stile aber nicht.",
        markUnderline: "Unterstrichen",
        markTask: "Aufgabenliste",
        markTextColor: "Textfarbe",
        markHighlight: "Markierung",
        markClearFormatting: "Formatierung entfernen",
        colorDefault: "Standard",
        highlightNone: "Keine",
        colors: ["Rot", "Orange", "Gelb", "Grün", "Blau", "Violett", "Pink", "Grau"],
        copyAsMarkdown: "Als Markdown kopieren",
        linkTitle: "Link",
        linkPrompt: "Webadresse",
        linkRemove: "Link entfernen",
        exportRTF: "Formatierter Text (.rtf)",
        exportMarkdown: "Markdown (.md)",
        exportPlain: "Reiner Text (.txt)"
    )

    static let fr = ScratchpadRichTranslation(
        textFormatTitle: "Format du texte",
        textFormatRich: "Texte enrichi",
        textFormatMarkdown: "Markdown",
        textFormatCaption: "Le texte enrichi conserve les couleurs et les surlignages. Modifier une note en Markdown conserve les mots, mais retire ces styles.",
        markUnderline: "Souligné",
        markTask: "Liste de tâches",
        markTextColor: "Couleur du texte",
        markHighlight: "Surlignage",
        markClearFormatting: "Effacer la mise en forme",
        colorDefault: "Par défaut",
        highlightNone: "Aucun",
        colors: ["Rouge", "Orange", "Jaune", "Vert", "Bleu", "Violet", "Rose", "Gris"],
        copyAsMarkdown: "Copier en Markdown",
        linkTitle: "Lien",
        linkPrompt: "Adresse web",
        linkRemove: "Supprimer le lien",
        exportRTF: "Texte enrichi (.rtf)",
        exportMarkdown: "Markdown (.md)",
        exportPlain: "Texte brut (.txt)"
    )

    static let it = ScratchpadRichTranslation(
        textFormatTitle: "Formato del testo",
        textFormatRich: "Testo formattato",
        textFormatMarkdown: "Markdown",
        textFormatCaption: "Il testo formattato mantiene colori ed evidenziazioni. Modificare una nota in Markdown mantiene le parole, ma rimuove questi stili.",
        markUnderline: "Sottolineato",
        markTask: "Elenco attività",
        markTextColor: "Colore del testo",
        markHighlight: "Evidenziazione",
        markClearFormatting: "Rimuovi formattazione",
        colorDefault: "Predefinito",
        highlightNone: "Nessuna",
        colors: ["Rosso", "Arancione", "Giallo", "Verde", "Blu", "Viola", "Rosa", "Grigio"],
        copyAsMarkdown: "Copia come Markdown",
        linkTitle: "Collegamento",
        linkPrompt: "Indirizzo web",
        linkRemove: "Rimuovi collegamento",
        exportRTF: "Testo formattato (.rtf)",
        exportMarkdown: "Markdown (.md)",
        exportPlain: "Testo semplice (.txt)"
    )

    static let ja = ScratchpadRichTranslation(
        textFormatTitle: "テキスト形式",
        textFormatRich: "リッチテキスト",
        textFormatMarkdown: "Markdown",
        textFormatCaption: "リッチテキストでは色とハイライトが保持されます。Markdownでメモを編集すると、文字は残りますがこれらのスタイルは失われます。",
        markUnderline: "下線",
        markTask: "タスクリスト",
        markTextColor: "文字の色",
        markHighlight: "ハイライト",
        markClearFormatting: "書式をクリア",
        colorDefault: "デフォルト",
        highlightNone: "なし",
        colors: ["赤", "オレンジ", "黄", "緑", "青", "紫", "ピンク", "グレイ"],
        copyAsMarkdown: "Markdownとしてコピー",
        linkTitle: "リンク",
        linkPrompt: "Webアドレス",
        linkRemove: "リンクを削除",
        exportRTF: "リッチテキスト (.rtf)",
        exportMarkdown: "Markdown (.md)",
        exportPlain: "プレーンテキスト (.txt)"
    )

    static let ko = ScratchpadRichTranslation(
        textFormatTitle: "텍스트 형식",
        textFormatRich: "서식 있는 텍스트",
        textFormatMarkdown: "Markdown",
        textFormatCaption: "서식 있는 텍스트는 색상과 하이라이트를 유지합니다. Markdown으로 메모를 편집하면 글자는 남지만 이 스타일은 사라집니다.",
        markUnderline: "밑줄",
        markTask: "할 일 목록",
        markTextColor: "텍스트 색상",
        markHighlight: "하이라이트",
        markClearFormatting: "서식 지우기",
        colorDefault: "기본",
        highlightNone: "없음",
        colors: ["빨간색", "주황색", "노란색", "초록색", "파란색", "보라색", "분홍색", "회색"],
        copyAsMarkdown: "Markdown으로 복사",
        linkTitle: "링크",
        linkPrompt: "웹 주소",
        linkRemove: "링크 제거",
        exportRTF: "서식 있는 텍스트 (.rtf)",
        exportMarkdown: "Markdown (.md)",
        exportPlain: "일반 텍스트 (.txt)"
    )

    static let zhHans = ScratchpadRichTranslation(
        textFormatTitle: "文本格式",
        textFormatRich: "富文本",
        textFormatMarkdown: "Markdown",
        textFormatCaption: "富文本会保留颜色和高亮。以 Markdown 编辑笔记会保留文字，但会去掉这些样式。",
        markUnderline: "下划线",
        markTask: "任务列表",
        markTextColor: "文字颜色",
        markHighlight: "高亮",
        markClearFormatting: "清除格式",
        colorDefault: "默认",
        highlightNone: "无",
        colors: ["红色", "橙色", "黄色", "绿色", "蓝色", "紫色", "粉色", "灰色"],
        copyAsMarkdown: "拷贝为 Markdown",
        linkTitle: "链接",
        linkPrompt: "网址",
        linkRemove: "移除链接",
        exportRTF: "富文本 (.rtf)",
        exportMarkdown: "Markdown (.md)",
        exportPlain: "纯文本 (.txt)"
    )

    static let zhTW = ScratchpadRichTranslation(
        textFormatTitle: "文字格式",
        textFormatRich: "格式化文字",
        textFormatMarkdown: "Markdown",
        textFormatCaption: "格式化文字會保留顏色和螢光標示。以 Markdown 編輯筆記會保留文字，但會移除這些樣式。",
        markUnderline: "底線",
        markTask: "待辦事項列表",
        markTextColor: "文字顏色",
        markHighlight: "螢光標示",
        markClearFormatting: "清除格式",
        colorDefault: "預設",
        highlightNone: "無",
        colors: ["紅色", "橙色", "黃色", "綠色", "藍色", "紫色", "粉紅色", "灰色"],
        copyAsMarkdown: "拷貝為 Markdown",
        linkTitle: "連結",
        linkPrompt: "網址",
        linkRemove: "移除連結",
        exportRTF: "格式化文字 (.rtf)",
        exportMarkdown: "Markdown (.md)",
        exportPlain: "純文字 (.txt)"
    )

    static let zhHK = ScratchpadRichTranslation(
        textFormatTitle: "文字格式",
        textFormatRich: "格式化文字",
        textFormatMarkdown: "Markdown",
        textFormatCaption: "格式化文字會保留顏色和螢光標示。以 Markdown 編輯筆記會保留文字，但會移除這些樣式。",
        markUnderline: "底線",
        markTask: "待辦事項列表",
        markTextColor: "文字顏色",
        markHighlight: "螢光標示",
        markClearFormatting: "清除格式",
        colorDefault: "預設",
        highlightNone: "無",
        colors: ["紅色", "橙色", "黃色", "綠色", "藍色", "紫色", "粉紅色", "灰色"],
        copyAsMarkdown: "拷貝為 Markdown",
        linkTitle: "連結",
        linkPrompt: "網址",
        linkRemove: "移除連結",
        exportRTF: "格式化文字 (.rtf)",
        exportMarkdown: "Markdown (.md)",
        exportPlain: "純文字 (.txt)"
    )

    static let uk = ScratchpadRichTranslation(
        textFormatTitle: "Формат тексту",
        textFormatRich: "Форматований текст",
        textFormatMarkdown: "Markdown",
        textFormatCaption: "Форматований текст зберігає кольори й виділення. Якщо редагувати нотатку в Markdown, слова залишаться, а ці стилі зникнуть.",
        markUnderline: "Підкреслений",
        markTask: "Список завдань",
        markTextColor: "Колір тексту",
        markHighlight: "Виділення",
        markClearFormatting: "Очистити форматування",
        colorDefault: "Типовий",
        highlightNone: "Немає",
        colors: ["Червоний", "Помаранчевий", "Жовтий", "Зелений", "Синій", "Фіолетовий", "Рожевий", "Сірий"],
        copyAsMarkdown: "Скопіювати як Markdown",
        linkTitle: "Посилання",
        linkPrompt: "Вебадреса",
        linkRemove: "Вилучити посилання",
        exportRTF: "Форматований текст (.rtf)",
        exportMarkdown: "Markdown (.md)",
        exportPlain: "Простий текст (.txt)"
    )
}
