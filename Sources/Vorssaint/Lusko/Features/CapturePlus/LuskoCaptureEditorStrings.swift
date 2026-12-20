// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The editor's tooltips that had no words of their own (undo, zoom, the text size
// steps, the line weights) and the shape fill control, in every language the app
// speaks. TEST-LINKED: compiled into the unit-test binary, which checks that each
// language fills every string.

import Foundation

struct LuskoCaptureEditorStrings {
    let undo: String
    let redo: String
    let zoomToFit: String
    let actualSize: String
    let zoom: String
    let saveMore: String
    let textSmaller: String
    let textLarger: String
    let borderColor: String
    let fillColor: String
    let noFill: String
    let strokeThin: String
    let strokeMedium: String
    let strokeThick: String

    func strokeName(_ stroke: ScreenshotSupport.StrokeID) -> String {
        switch stroke {
        case .small: return strokeThin
        case .medium: return strokeMedium
        case .large: return strokeThick
        }
    }

    var all: [String] {
        [undo, redo, zoomToFit, actualSize, zoom, saveMore, textSmaller, textLarger,
         borderColor, fillColor, noFill, strokeThin, strokeMedium, strokeThick]
    }

    /// A control's name with the keys that do the same, the way the tool buttons show theirs.
    static func withShortcut(_ title: String, _ shortcut: String) -> String {
        "\(title)  (\(shortcut))"
    }
}

extension FeatureStrings {
    static func captureEditor(_ language: AppLanguage) -> LuskoCaptureEditorStrings {
        switch language {
        case .enUS: return LuskoCaptureEditorStrings(
            undo: "Undo", redo: "Redo",
            zoomToFit: "Fit to window", actualSize: "Actual size", zoom: "Zoom",
            saveMore: "More ways to save",
            textSmaller: "Smaller text", textLarger: "Larger text",
            borderColor: "Border color", fillColor: "Fill color", noFill: "No fill",
            strokeThin: "Thin", strokeMedium: "Medium", strokeThick: "Thick")
        case .ptBR: return LuskoCaptureEditorStrings(
            undo: "Desfazer", redo: "Refazer",
            zoomToFit: "Ajustar à janela", actualSize: "Tamanho real", zoom: "Zoom",
            saveMore: "Mais formas de salvar",
            textSmaller: "Texto menor", textLarger: "Texto maior",
            borderColor: "Cor da borda", fillColor: "Cor de preenchimento", noFill: "Sem preenchimento",
            strokeThin: "Fina", strokeMedium: "Média", strokeThick: "Grossa")
        case .ru: return LuskoCaptureEditorStrings(
            undo: "Отменить", redo: "Повторить",
            zoomToFit: "По размеру окна", actualSize: "Реальный размер", zoom: "Масштаб",
            saveMore: "Другие способы сохранить",
            textSmaller: "Уменьшить текст", textLarger: "Увеличить текст",
            borderColor: "Цвет рамки", fillColor: "Цвет заливки", noFill: "Без заливки",
            strokeThin: "Тонкая", strokeMedium: "Средняя", strokeThick: "Толстая")
        case .es: return LuskoCaptureEditorStrings(
            undo: "Deshacer", redo: "Rehacer",
            zoomToFit: "Ajustar a la ventana", actualSize: "Tamaño real", zoom: "Zoom",
            saveMore: "Más formas de guardar",
            textSmaller: "Texto más pequeño", textLarger: "Texto más grande",
            borderColor: "Color del borde", fillColor: "Color de relleno", noFill: "Sin relleno",
            strokeThin: "Fino", strokeMedium: "Medio", strokeThick: "Grueso")
        case .de: return LuskoCaptureEditorStrings(
            undo: "Widerrufen", redo: "Wiederholen",
            zoomToFit: "An Fenster anpassen", actualSize: "Originalgröße", zoom: "Zoom",
            saveMore: "Weitere Möglichkeiten zum Sichern",
            textSmaller: "Kleinere Schrift", textLarger: "Größere Schrift",
            borderColor: "Rahmenfarbe", fillColor: "Füllfarbe", noFill: "Keine Füllung",
            strokeThin: "Dünn", strokeMedium: "Mittel", strokeThick: "Dick")
        case .fr: return LuskoCaptureEditorStrings(
            undo: "Annuler", redo: "Rétablir",
            zoomToFit: "Ajuster à la fenêtre", actualSize: "Taille réelle", zoom: "Zoom",
            saveMore: "Autres façons d’enregistrer",
            textSmaller: "Texte plus petit", textLarger: "Texte plus grand",
            borderColor: "Couleur de la bordure", fillColor: "Couleur de remplissage",
            noFill: "Aucun remplissage",
            strokeThin: "Fin", strokeMedium: "Moyen", strokeThick: "Épais")
        case .it: return LuskoCaptureEditorStrings(
            undo: "Annulla", redo: "Ripeti",
            zoomToFit: "Adatta alla finestra", actualSize: "Dimensioni reali", zoom: "Zoom",
            saveMore: "Altri modi per salvare",
            textSmaller: "Testo più piccolo", textLarger: "Testo più grande",
            borderColor: "Colore del bordo", fillColor: "Colore di riempimento",
            noFill: "Nessun riempimento",
            strokeThin: "Sottile", strokeMedium: "Medio", strokeThick: "Spesso")
        case .ja: return LuskoCaptureEditorStrings(
            undo: "取り消す", redo: "やり直す",
            zoomToFit: "ウインドウに合わせる", actualSize: "実際のサイズ", zoom: "ズーム",
            saveMore: "その他の保存方法",
            textSmaller: "文字を小さく", textLarger: "文字を大きく",
            borderColor: "枠線の色", fillColor: "塗りつぶしの色", noFill: "塗りつぶしなし",
            strokeThin: "細い", strokeMedium: "標準", strokeThick: "太い")
        case .ko: return LuskoCaptureEditorStrings(
            undo: "실행 취소", redo: "실행 복귀",
            zoomToFit: "윈도우에 맞추기", actualSize: "실제 크기", zoom: "확대/축소",
            saveMore: "다른 저장 방법",
            textSmaller: "텍스트 작게", textLarger: "텍스트 크게",
            borderColor: "테두리 색상", fillColor: "채우기 색상", noFill: "채우기 없음",
            strokeThin: "가늘게", strokeMedium: "보통", strokeThick: "굵게")
        case .uk: return LuskoCaptureEditorStrings(
            undo: "Відмінити", redo: "Повторити",
            zoomToFit: "За розміром вікна", actualSize: "Реальний розмір", zoom: "Масштаб",
            saveMore: "Інші способи зберегти",
            textSmaller: "Зменшити текст", textLarger: "Збільшити текст",
            borderColor: "Колір рамки", fillColor: "Колір заливки", noFill: "Без заливки",
            strokeThin: "Тонка", strokeMedium: "Середня", strokeThick: "Товста")
        case .zhHans: return LuskoCaptureEditorStrings(
            undo: "撤销", redo: "重做",
            zoomToFit: "适合窗口", actualSize: "实际大小", zoom: "缩放",
            saveMore: "更多存储方式",
            textSmaller: "缩小文字", textLarger: "放大文字",
            borderColor: "边框颜色", fillColor: "填充颜色", noFill: "无填充",
            strokeThin: "细", strokeMedium: "中", strokeThick: "粗")
        case .zhTW: return LuskoCaptureEditorStrings(
            undo: "還原", redo: "重做",
            zoomToFit: "符合視窗大小", actualSize: "實際大小", zoom: "縮放",
            saveMore: "更多儲存方式",
            textSmaller: "縮小文字", textLarger: "放大文字",
            borderColor: "邊框顏色", fillColor: "填色", noFill: "無填色",
            strokeThin: "細", strokeMedium: "中", strokeThick: "粗")
        case .zhHK: return LuskoCaptureEditorStrings(
            undo: "還原", redo: "重做",
            zoomToFit: "符合視窗大小", actualSize: "實際大小", zoom: "縮放",
            saveMore: "更多儲存方式",
            textSmaller: "縮小文字", textLarger: "放大文字",
            borderColor: "邊框顏色", fillColor: "填色", noFill: "沒有填色",
            strokeThin: "幼", strokeMedium: "中", strokeThick: "粗")
        }
    }
}
