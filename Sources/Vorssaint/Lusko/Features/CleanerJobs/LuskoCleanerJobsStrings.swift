// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleaner, the words of the new finders, in every language the app speaks.

import Foundation

struct LuskoCleanerJobsStrings: Sendable {
    let history: String
    let trackingCookies: String
    let cookiesFormat: String
    let quitFirstFormat: String
    let needsAccessFormat: String
    let databaseBusy: String
    let dockerMissing: String
    let dockerNotRunning: String
    let imageInUse: String
    let untagged: String

    static func localized(_ language: AppLanguage) -> LuskoCleanerJobsStrings {
        switch language {
        case .enUS: return .enUS
        case .ptBR: return .ptBR
        case .es: return .es
        case .ru: return .ru
        case .de: return .de
        case .fr: return .fr
        case .it: return .it
        case .ja: return .ja
        case .ko: return .ko
        case .uk: return .uk
        case .zhHans: return .zhHans
        case .zhTW: return .zhTW
        case .zhHK: return .zhHK
        }
    }

    static let enUS = LuskoCleanerJobsStrings(
        history: "History",
        trackingCookies: "Tracking cookies",
        cookiesFormat: "Cookies: %d",
        quitFirstFormat: "Quit %@ first",
        needsAccessFormat: "%@ could not be read. Allow Full Disk Access, then reopen Lusko.",
        databaseBusy: "The database is in use",
        dockerMissing: "Docker is not installed",
        dockerNotRunning: "Docker is not running",
        imageInUse: "A container uses this image",
        untagged: "Untagged image")

    static let ptBR = LuskoCleanerJobsStrings(
        history: "Histórico",
        trackingCookies: "Cookies de rastreamento",
        cookiesFormat: "Cookies: %d",
        quitFirstFormat: "Encerre o %@ primeiro",
        needsAccessFormat: "Não foi possível ler o %@. Permita Acesso Total ao Disco e reabra o Lusko.",
        databaseBusy: "O banco de dados está em uso",
        dockerMissing: "O Docker não está instalado",
        dockerNotRunning: "O Docker não está em execução",
        imageInUse: "Um contêiner usa esta imagem",
        untagged: "Imagem sem tag")

    static let es = LuskoCleanerJobsStrings(
        history: "Historial",
        trackingCookies: "Cookies de seguimiento",
        cookiesFormat: "Cookies: %d",
        quitFirstFormat: "Sal primero de %@",
        needsAccessFormat: "No se pudo leer %@. Permite el Acceso total al disco y vuelve a abrir Lusko.",
        databaseBusy: "La base de datos está en uso",
        dockerMissing: "Docker no está instalado",
        dockerNotRunning: "Docker no se está ejecutando",
        imageInUse: "Un contenedor usa esta imagen",
        untagged: "Imagen sin etiqueta")

    static let ru = LuskoCleanerJobsStrings(
        history: "История",
        trackingCookies: "Отслеживающие cookie",
        cookiesFormat: "Файлов cookie: %d",
        quitFirstFormat: "Сначала закройте %@",
        needsAccessFormat: "Не удалось прочитать %@. Разрешите полный доступ к диску и откройте Lusko заново.",
        databaseBusy: "База данных занята",
        dockerMissing: "Docker не установлен",
        dockerNotRunning: "Docker не запущен",
        imageInUse: "Этот образ используется контейнером",
        untagged: "Образ без тега")

    static let de = LuskoCleanerJobsStrings(
        history: "Verlauf",
        trackingCookies: "Tracking-Cookies",
        cookiesFormat: "Cookies: %d",
        quitFirstFormat: "Beende zuerst %@",
        needsAccessFormat: "%@ konnte nicht gelesen werden. Erlaube den Festplattenvollzugriff und öffne Lusko neu.",
        databaseBusy: "Die Datenbank wird gerade verwendet",
        dockerMissing: "Docker ist nicht installiert",
        dockerNotRunning: "Docker läuft nicht",
        imageInUse: "Ein Container verwendet dieses Image",
        untagged: "Image ohne Tag")

    static let fr = LuskoCleanerJobsStrings(
        history: "Historique",
        trackingCookies: "Cookies de suivi",
        cookiesFormat: "Cookies: %d",
        quitFirstFormat: "Quittez d’abord %@",
        needsAccessFormat: "Impossible de lire %@. Autorisez l’accès complet au disque, puis rouvrez Lusko.",
        databaseBusy: "La base de données est en cours d’utilisation",
        dockerMissing: "Docker n’est pas installé",
        dockerNotRunning: "Docker n’est pas lancé",
        imageInUse: "Un conteneur utilise cette image",
        untagged: "Image sans étiquette")

    static let it = LuskoCleanerJobsStrings(
        history: "Cronologia",
        trackingCookies: "Cookie di tracciamento",
        cookiesFormat: "Cookie: %d",
        quitFirstFormat: "Prima esci da %@",
        needsAccessFormat: "Impossibile leggere %@. Consenti l’Accesso completo al disco, poi riapri Lusko.",
        databaseBusy: "Il database è in uso",
        dockerMissing: "Docker non è installato",
        dockerNotRunning: "Docker non è in esecuzione",
        imageInUse: "Un container usa questa immagine",
        untagged: "Immagine senza tag")

    static let ja = LuskoCleanerJobsStrings(
        history: "履歴",
        trackingCookies: "トラッキングCookie",
        cookiesFormat: "Cookie %d個",
        quitFirstFormat: "先に%@を終了してください",
        needsAccessFormat: "%@を読み取れませんでした。フルディスクアクセスを許可してLuskoを開き直してください。",
        databaseBusy: "データベースは使用中です",
        dockerMissing: "Dockerがインストールされていません",
        dockerNotRunning: "Dockerが実行されていません",
        imageInUse: "コンテナがこのイメージを使用しています",
        untagged: "タグなしのイメージ")

    static let ko = LuskoCleanerJobsStrings(
        history: "방문 기록",
        trackingCookies: "추적 쿠키",
        cookiesFormat: "쿠키 %d개",
        quitFirstFormat: "먼저 %@을(를) 종료하세요",
        needsAccessFormat: "%@을(를) 읽을 수 없습니다. 전체 디스크 접근 권한을 허용한 다음 Lusko를 다시 여세요.",
        databaseBusy: "데이터베이스가 사용 중입니다",
        dockerMissing: "Docker가 설치되어 있지 않습니다",
        dockerNotRunning: "Docker가 실행 중이 아닙니다",
        imageInUse: "컨테이너가 이 이미지를 사용 중입니다",
        untagged: "태그 없는 이미지")

    static let uk = LuskoCleanerJobsStrings(
        history: "Історія",
        trackingCookies: "Файли cookie стеження",
        cookiesFormat: "Файлів cookie: %d",
        quitFirstFormat: "Спочатку закрийте %@",
        needsAccessFormat: "Не вдалося прочитати %@. Дозвольте повний доступ до диска й відкрийте Lusko знову.",
        databaseBusy: "База даних зайнята",
        dockerMissing: "Docker не встановлено",
        dockerNotRunning: "Docker не запущено",
        imageInUse: "Цей образ використовується контейнером",
        untagged: "Образ без тега")

    static let zhHans = LuskoCleanerJobsStrings(
        history: "历史记录",
        trackingCookies: "跟踪 Cookie",
        cookiesFormat: "%d 个 Cookie",
        quitFirstFormat: "请先退出 %@",
        needsAccessFormat: "无法读取 %@。请允许完全磁盘访问权限，然后重新打开 Lusko。",
        databaseBusy: "数据库正在使用中",
        dockerMissing: "未安装 Docker",
        dockerNotRunning: "Docker 未运行",
        imageInUse: "有容器正在使用此镜像",
        untagged: "无标签镜像")

    static let zhTW = LuskoCleanerJobsStrings(
        history: "瀏覽記錄",
        trackingCookies: "追蹤 Cookie",
        cookiesFormat: "%d 個 Cookie",
        quitFirstFormat: "請先結束 %@",
        needsAccessFormat: "無法讀取 %@。請允許完全取用磁碟，然後重新打開 Lusko。",
        databaseBusy: "資料庫正在使用中",
        dockerMissing: "未安裝 Docker",
        dockerNotRunning: "Docker 未執行",
        imageInUse: "有容器正在使用此映像檔",
        untagged: "無標籤的映像檔")

    static let zhHK = LuskoCleanerJobsStrings(
        history: "瀏覽紀錄",
        trackingCookies: "追蹤 Cookie",
        cookiesFormat: "%d 個 Cookie",
        quitFirstFormat: "請先結束 %@",
        needsAccessFormat: "無法讀取 %@。請允許完全取用磁碟，然後重新打開 Lusko。",
        databaseBusy: "資料庫正在使用中",
        dockerMissing: "未安裝 Docker",
        dockerNotRunning: "Docker 未執行",
        imageInUse: "有容器正在使用此映像檔",
        untagged: "沒有標籤的映像檔")
}
