// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko

import Foundation

/// Localized strings for the recorder's teleprompter.
struct RecorderPrompterStrings {
    let title: String
    let show: String
    let hide: String
    let caption: String
    let scriptLabel: String
    let emptyScript: String
    let speedLabel: String
    let sizeLabel: String
    let play: String
    let pause: String
    let restart: String
    let slower: String
    let faster: String
    let smaller: String
    let larger: String
    let close: String
}

extension FeatureStrings {
    static func recorderPrompter(_ language: AppLanguage) -> RecorderPrompterStrings {
        switch language {
        case .enUS: return .enUS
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
}

extension RecorderPrompterStrings {
    static let enUS = RecorderPrompterStrings(
        title: "Teleprompter",
        show: "Show teleprompter",
        hide: "Hide teleprompter",
        caption: "A floating script under the camera. Lusko recordings leave it out; other apps, such as video calls, may still show it.",
        scriptLabel: "Script",
        emptyScript: "Add your script in the Screen Recorder settings.",
        speedLabel: "Scroll speed",
        sizeLabel: "Text size",
        play: "Scroll",
        pause: "Pause",
        restart: "Back to the start",
        slower: "Slower",
        faster: "Faster",
        smaller: "Smaller text",
        larger: "Larger text",
        close: "Close")

    static let ptBR = RecorderPrompterStrings(
        title: "Teleprompter",
        show: "Mostrar teleprompter",
        hide: "Ocultar teleprompter",
        caption: "Um roteiro flutuante abaixo da câmera. As gravações do Lusko não o incluem; outros apps, como os de videochamada, ainda podem mostrá-lo.",
        scriptLabel: "Roteiro",
        emptyScript: "Adicione o roteiro nos ajustes do Gravador de Tela.",
        speedLabel: "Velocidade da rolagem",
        sizeLabel: "Tamanho do texto",
        play: "Rolar",
        pause: "Pausar",
        restart: "Voltar ao início",
        slower: "Mais devagar",
        faster: "Mais rápido",
        smaller: "Texto menor",
        larger: "Texto maior",
        close: "Fechar")

    static let ru = RecorderPrompterStrings(
        title: "Телесуфлёр",
        show: "Показать телесуфлёр",
        hide: "Скрыть телесуфлёр",
        caption: "Плавающий текст под камерой. В записи Lusko он не попадает, но другие приложения, например для видеозвонков, могут его показывать.",
        scriptLabel: "Текст",
        emptyScript: "Добавьте текст в настройках записи экрана.",
        speedLabel: "Скорость прокрутки",
        sizeLabel: "Размер текста",
        play: "Прокрутить",
        pause: "Пауза",
        restart: "В начало",
        slower: "Медленнее",
        faster: "Быстрее",
        smaller: "Мельче",
        larger: "Крупнее",
        close: "Закрыть")

    static let es = RecorderPrompterStrings(
        title: "Teleprompter",
        show: "Mostrar teleprompter",
        hide: "Ocultar teleprompter",
        caption: "Un guion flotante debajo de la cámara. Las grabaciones de Lusko no lo incluyen; otras apps, como las de videollamada, pueden seguir mostrándolo.",
        scriptLabel: "Guion",
        emptyScript: "Añade el guion en los ajustes de la grabadora de pantalla.",
        speedLabel: "Velocidad de desplazamiento",
        sizeLabel: "Tamaño del texto",
        play: "Desplazar",
        pause: "Pausar",
        restart: "Volver al principio",
        slower: "Más despacio",
        faster: "Más rápido",
        smaller: "Texto más pequeño",
        larger: "Texto más grande",
        close: "Cerrar")

    static let de = RecorderPrompterStrings(
        title: "Teleprompter",
        show: "Teleprompter anzeigen",
        hide: "Teleprompter ausblenden",
        caption: "Ein schwebendes Skript unter der Kamera. In Lusko-Aufnahmen erscheint es nicht; andere Apps, etwa für Videoanrufe, können es trotzdem zeigen.",
        scriptLabel: "Skript",
        emptyScript: "Füge dein Skript in den Einstellungen der Bildschirmaufnahme ein.",
        speedLabel: "Scrolltempo",
        sizeLabel: "Textgröße",
        play: "Scrollen",
        pause: "Pause",
        restart: "Zum Anfang",
        slower: "Langsamer",
        faster: "Schneller",
        smaller: "Kleinere Schrift",
        larger: "Größere Schrift",
        close: "Schließen")

    static let fr = RecorderPrompterStrings(
        title: "Prompteur",
        show: "Afficher le prompteur",
        hide: "Masquer le prompteur",
        caption: "Un texte flottant sous la caméra. Les enregistrements Lusko ne l’incluent pas ; d’autres apps, comme la visioconférence, peuvent toujours l’afficher.",
        scriptLabel: "Texte",
        emptyScript: "Ajoutez votre texte dans les réglages de l’enregistreur d’écran.",
        speedLabel: "Vitesse de défilement",
        sizeLabel: "Taille du texte",
        play: "Faire défiler",
        pause: "Pause",
        restart: "Revenir au début",
        slower: "Plus lent",
        faster: "Plus rapide",
        smaller: "Texte plus petit",
        larger: "Texte plus grand",
        close: "Fermer")

    static let it = RecorderPrompterStrings(
        title: "Gobbo",
        show: "Mostra il gobbo",
        hide: "Nascondi il gobbo",
        caption: "Un copione mobile sotto la fotocamera. Le registrazioni di Lusko non lo includono; altre app, come quelle di videochiamata, potrebbero mostrarlo.",
        scriptLabel: "Copione",
        emptyScript: "Aggiungi il copione nelle impostazioni del registratore schermo.",
        speedLabel: "Velocità di scorrimento",
        sizeLabel: "Dimensione del testo",
        play: "Scorri",
        pause: "Pausa",
        restart: "Torna all’inizio",
        slower: "Più lento",
        faster: "Più veloce",
        smaller: "Testo più piccolo",
        larger: "Testo più grande",
        close: "Chiudi")

    static let ja = RecorderPrompterStrings(
        title: "テレプロンプター",
        show: "テレプロンプターを表示",
        hide: "テレプロンプターを隠す",
        caption: "カメラの下に浮かぶ原稿です。Luskoの録画には映りません。ビデオ通話などのほかのアプリには映ることがあります。",
        scriptLabel: "原稿",
        emptyScript: "画面収録の設定に原稿を入力してください。",
        speedLabel: "スクロール速度",
        sizeLabel: "文字サイズ",
        play: "スクロール",
        pause: "一時停止",
        restart: "最初に戻る",
        slower: "遅くする",
        faster: "速くする",
        smaller: "文字を小さく",
        larger: "文字を大きく",
        close: "閉じる")

    static let ko = RecorderPrompterStrings(
        title: "텔레프롬프터",
        show: "텔레프롬프터 보기",
        hide: "텔레프롬프터 가리기",
        caption: "카메라 아래에 떠 있는 대본입니다. Lusko 녹화에는 나오지 않지만, 영상 통화 같은 다른 앱에는 보일 수 있습니다.",
        scriptLabel: "대본",
        emptyScript: "화면 기록 설정에서 대본을 입력하세요.",
        speedLabel: "스크롤 속도",
        sizeLabel: "글자 크기",
        play: "스크롤",
        pause: "일시 정지",
        restart: "처음으로",
        slower: "느리게",
        faster: "빠르게",
        smaller: "글자 작게",
        larger: "글자 크게",
        close: "닫기")

    static let zhHans = RecorderPrompterStrings(
        title: "提词器",
        show: "显示提词器",
        hide: "隐藏提词器",
        caption: "摄像头下方的悬浮稿件。Lusko 录制内容中不会出现；视频通话等其他应用仍可能显示它。",
        scriptLabel: "稿件",
        emptyScript: "请在屏幕录制设置中添加稿件。",
        speedLabel: "滚动速度",
        sizeLabel: "文字大小",
        play: "滚动",
        pause: "暂停",
        restart: "回到开头",
        slower: "慢一些",
        faster: "快一些",
        smaller: "缩小文字",
        larger: "放大文字",
        close: "关闭")

    static let zhTW = RecorderPrompterStrings(
        title: "提詞機",
        show: "顯示提詞機",
        hide: "隱藏提詞機",
        caption: "鏡頭下方的浮動講稿。Lusko 的錄製內容不會包含它；視訊通話等其他 App 仍可能顯示它。",
        scriptLabel: "講稿",
        emptyScript: "請在螢幕錄製設定中加入講稿。",
        speedLabel: "捲動速度",
        sizeLabel: "文字大小",
        play: "捲動",
        pause: "暫停",
        restart: "回到開頭",
        slower: "慢一點",
        faster: "快一點",
        smaller: "縮小文字",
        larger: "放大文字",
        close: "關閉")

    static let zhHK = RecorderPrompterStrings(
        title: "提詞機",
        show: "顯示提詞機",
        hide: "隱藏提詞機",
        caption: "鏡頭下方的浮動講稿。Lusko 的錄影不會包含它；視像通話等其他 App 仍可能顯示它。",
        scriptLabel: "講稿",
        emptyScript: "請在螢幕錄影設定中加入講稿。",
        speedLabel: "捲動速度",
        sizeLabel: "文字大小",
        play: "捲動",
        pause: "暫停",
        restart: "返回開頭",
        slower: "慢一點",
        faster: "快一點",
        smaller: "縮小文字",
        larger: "放大文字",
        close: "關閉")

    static let uk = RecorderPrompterStrings(
        title: "Телесуфлер",
        show: "Показати телесуфлер",
        hide: "Сховати телесуфлер",
        caption: "Плаваючий текст під камерою. У записи Lusko він не потрапляє, але інші програми, як-от для відеодзвінків, можуть його показувати.",
        scriptLabel: "Текст",
        emptyScript: "Додайте текст у параметрах запису екрана.",
        speedLabel: "Швидкість прокручування",
        sizeLabel: "Розмір тексту",
        play: "Прокрутити",
        pause: "Пауза",
        restart: "На початок",
        slower: "Повільніше",
        faster: "Швидше",
        smaller: "Дрібніше",
        larger: "Більше",
        close: "Закрити")
}
