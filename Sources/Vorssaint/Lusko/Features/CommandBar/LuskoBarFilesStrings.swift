// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Words for Add Downloads and the saved screenshot files switch on the Command Bar's settings page, in every language the app
// speaks. TEST-LINKED.

struct LuskoBarFilesStrings {
    let addDownloads: String
    let screenshotToggle: String
    let screenshotCaption: String
    /// macOS refused the folder.
    let denied: String

    static func current(_ language: AppLanguage) -> LuskoBarFilesStrings {
        switch language {
        case .enUS:
            return LuskoBarFilesStrings(
                addDownloads: "Add Downloads",
                screenshotToggle: "Find words in saved screenshot files",
                screenshotCaption: "Uses the index macOS keeps, on this Mac. macOS asks for access when you turn this on. Folders searched:",
                denied: "macOS did not allow access. Allow Lusko under System Settings, Privacy & Security, Files & Folders, then try again.")
        case .ptBR:
            return LuskoBarFilesStrings(
                addDownloads: "Adicionar Downloads",
                screenshotToggle: "Encontrar palavras em capturas de tela salvas",
                screenshotCaption: "Usa o índice que o macOS mantém, neste Mac. O macOS pede acesso quando você ativa esta opção. Pastas pesquisadas:",
                denied: "O macOS não permitiu o acesso. Autorize o Lusko em Ajustes do Sistema, Privacidade e Segurança, Arquivos e Pastas, e tente novamente.")
        case .ru:
            return LuskoBarFilesStrings(
                addDownloads: "Добавить «Загрузки»",
                screenshotToggle: "Искать слова в сохранённых снимках экрана",
                screenshotCaption: "Используется индекс macOS на этом Mac. При включении macOS запросит доступ. Папки поиска:",
                denied: "macOS не разрешила доступ. Разрешите его для Lusko в «Системных настройках» → «Конфиденциальность и безопасность» → «Файлы и папки» и повторите.")
        case .es:
            return LuskoBarFilesStrings(
                addDownloads: "Añadir Descargas",
                screenshotToggle: "Buscar palabras en capturas de pantalla guardadas",
                screenshotCaption: "Usa el índice que mantiene macOS, en este Mac. macOS pide acceso al activarlo. Carpetas donde se busca:",
                denied: "macOS no permitió el acceso. Autoriza a Lusko en Ajustes del Sistema, Privacidad y seguridad, Archivos y carpetas, y vuelve a intentarlo.")
        case .de:
            return LuskoBarFilesStrings(
                addDownloads: "Downloads hinzufügen",
                screenshotToggle: "Wörter in gesicherten Bildschirmfotos finden",
                screenshotCaption: "Nutzt den Index von macOS auf diesem Mac. Beim Einschalten fragt macOS nach dem Zugriff. Durchsuchte Ordner:",
                denied: "macOS hat den Zugriff nicht erlaubt. Erlaube ihn für Lusko unter Systemeinstellungen, Datenschutz & Sicherheit, Dateien & Ordner, und versuche es erneut.")
        case .fr:
            return LuskoBarFilesStrings(
                addDownloads: "Ajouter Téléchargements",
                screenshotToggle: "Trouver des mots dans les captures d’écran enregistrées",
                screenshotCaption: "Utilise l’index tenu par macOS, sur ce Mac. macOS demande l’accès à l’activation. Dossiers parcourus :",
                denied: "macOS n’a pas autorisé l’accès. Autorisez Lusko dans Réglages Système, Confidentialité et sécurité, Fichiers et dossiers, puis réessayez.")
        case .it:
            return LuskoBarFilesStrings(
                addDownloads: "Aggiungi Download",
                screenshotToggle: "Trova parole nelle istantanee salvate",
                screenshotCaption: "Usa l’indice di macOS, su questo Mac. macOS chiede l’accesso all’attivazione. Cartelle esaminate:",
                denied: "macOS non ha consentito l’accesso. Autorizza Lusko in Impostazioni di Sistema, Privacy e sicurezza, File e cartelle, poi riprova.")
        case .ja:
            return LuskoBarFilesStrings(
                addDownloads: "“ダウンロード”を追加",
                screenshotToggle: "保存したスクリーンショット内の文字を検索",
                screenshotCaption: "このMac上でmacOSが持つインデックスを使います。オンにするとmacOSがアクセスの許可を求めます。検索するフォルダ:",
                denied: "macOSがアクセスを許可しませんでした。システム設定の“プライバシーとセキュリティ”>“ファイルとフォルダ”でLuskoを許可して、もう一度お試しください。")
        case .ko:
            return LuskoBarFilesStrings(
                addDownloads: "다운로드 폴더 추가",
                screenshotToggle: "저장된 스크린샷 속 단어 찾기",
                screenshotCaption: "이 Mac에서 macOS가 관리하는 색인을 사용합니다. 켜면 macOS가 접근 권한을 요청합니다. 검색하는 폴더:",
                denied: "macOS가 접근을 허용하지 않았습니다. 시스템 설정 > 개인정보 보호 및 보안 > 파일 및 폴더에서 Lusko를 허용한 뒤 다시 시도하세요.")
        case .uk:
            return LuskoBarFilesStrings(
                addDownloads: "Додати «Завантаження»",
                screenshotToggle: "Шукати слова у збережених знімках екрана",
                screenshotCaption: "Використовується індекс macOS на цьому Mac. Після увімкнення macOS попросить доступ. Папки пошуку:",
                denied: "macOS не дозволила доступ. Дозвольте його для Lusko в «Системних параметрах» → «Приватність і безпека» → «Файли та папки» і повторіть.")
        case .zhHans:
            return LuskoBarFilesStrings(
                addDownloads: "添加“下载”文件夹",
                screenshotToggle: "查找已存储截屏中的文字",
                screenshotCaption: "使用 macOS 在这台 Mac 上维护的索引。开启时 macOS 会请求访问权限。搜索的文件夹：",
                denied: "macOS 未允许访问。请在“系统设置”>“隐私与安全性”>“文件与文件夹”中允许 Lusko，然后重试。")
        case .zhTW:
            return LuskoBarFilesStrings(
                addDownloads: "加入「下載項目」",
                screenshotToggle: "尋找已儲存截圖中的文字",
                screenshotCaption: "使用 macOS 在這部 Mac 上維護的索引。開啟時 macOS 會要求取用權限。搜尋的檔案夾：",
                denied: "macOS 未允許取用。請在「系統設定」>「隱私權與安全性」>「檔案與檔案夾」中允許 Lusko，然後再試一次。")
        case .zhHK:
            return LuskoBarFilesStrings(
                addDownloads: "加入「下載項目」",
                screenshotToggle: "尋找已儲存截圖中的文字",
                screenshotCaption: "使用 macOS 在這部 Mac 上維護的索引。開啟時 macOS 會要求取用權限。搜尋的資料夾：",
                denied: "macOS 未允許取用。請在「系統設定」>「私隱與保安」>「檔案與資料夾」中允許 Lusko，然後再試一次。")
        }
    }
}
