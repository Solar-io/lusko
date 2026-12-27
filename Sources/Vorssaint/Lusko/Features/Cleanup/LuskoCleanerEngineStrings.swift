// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleaner, the engine's words, in every language the app speaks.

import Foundation

struct LuskoCleanerEngineStrings: Sendable {
    let excluded: String
    let closed: String
    let network: String
    let readOnly: String
    let badFolder: String
    let badType: String
    let unreadable: String
    let scanAgain: String
    let trashKept: String
    let finderRefused: String

    static func localized(_ language: AppLanguage) -> LuskoCleanerEngineStrings {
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
}

extension LuskoCleanerEngineStrings {
    static let enUS = LuskoCleanerEngineStrings(
        excluded: "Your folder and file-type rules leave it out.",
        closed: "Cleaner never looks for files in this folder.",
        network: "Network folders are not looked in.",
        readOnly: "This disk is read-only.",
        badFolder: "This entry cannot be used. Type a path that starts with ~ or /, or one folder name.",
        badType: "Type a file type, such as iso or tar.gz.",
        unreadable: "The folder and file-type rules cannot be read. Nothing is looked at or cleaned until you reset them.",
        scanAgain: "Scan again to see what the new folders and types add.",
        trashKept: "The Trash holds something your rules keep, so it is not offered.",
        finderRefused: "Lusko is not allowed to control Finder. Allow it in System Settings, Privacy & Security, Automation, or empty the Trash in Finder.")
    static let ptBR = LuskoCleanerEngineStrings(
        excluded: "Suas regras de pastas e tipos de arquivo o deixam de fora.",
        closed: "O Cleaner nunca procura arquivos nesta pasta.",
        network: "Pastas de rede não são examinadas.",
        readOnly: "Este disco é somente leitura.",
        badFolder: "Esta entrada não pode ser usada. Digite um caminho começando com ~ ou /, ou o nome de uma pasta.",
        badType: "Digite um tipo de arquivo, como iso ou tar.gz.",
        unreadable: "As regras de pastas e tipos de arquivo não podem ser lidas. Nada será examinado nem limpo até você redefini-las.",
        scanAgain: "Faça uma nova busca para ver o que as novas pastas e tipos acrescentam.",
        trashKept: "O Lixo contém algo que suas regras mantêm, por isso não é oferecido.",
        finderRefused: "O Lusko não tem permissão para controlar o Finder. Permita em Ajustes do Sistema, Privacidade e Segurança, Automação, ou esvazie o Lixo no Finder.")
    static let es = LuskoCleanerEngineStrings(
        excluded: "Tus reglas de carpetas y tipos de archivo lo excluyen.",
        closed: "Cleaner nunca busca archivos en esta carpeta.",
        network: "No se examinan las carpetas de red.",
        readOnly: "Este disco es de solo lectura.",
        badFolder: "Esta entrada no se puede usar. Escribe una ruta que empiece por ~ o /, o el nombre de una carpeta.",
        badType: "Escribe un tipo de archivo, como iso o tar.gz.",
        unreadable: "No se pueden leer las reglas de carpetas y tipos de archivo. No se examinará ni limpiará nada hasta que las restablezcas.",
        scanAgain: "Vuelve a analizar para ver lo que añaden las nuevas carpetas y tipos.",
        trashKept: "La Papelera contiene algo que tus reglas conservan, así que no se ofrece.",
        finderRefused: "Lusko no tiene permiso para controlar el Finder. Permítelo en Ajustes del Sistema, Privacidad y seguridad, Automatización, o vacía la Papelera en el Finder.")
    static let ru = LuskoCleanerEngineStrings(
        excluded: "Он исключён вашими правилами папок и типов файлов.",
        closed: "Cleaner никогда не ищет файлы в этой папке.",
        network: "Сетевые папки не просматриваются.",
        readOnly: "Этот диск доступен только для чтения.",
        badFolder: "Эту запись нельзя использовать. Введите путь, начинающийся с ~ или /, или имя одной папки.",
        badType: "Введите тип файла, например iso или tar.gz.",
        unreadable: "Не удаётся прочитать правила папок и типов файлов. Ничего не будет просматриваться и удаляться, пока вы их не сбросите.",
        scanAgain: "Повторите сканирование, чтобы увидеть, что добавят новые папки и типы.",
        trashKept: "В Корзине есть то, что ваши правила сохраняют, поэтому она не предлагается.",
        finderRefused: "Lusko не разрешено управлять Finder. Разрешите это в Системных настройках, «Конфиденциальность и безопасность», «Автоматизация», или очистите Корзину в Finder.")
    static let de = LuskoCleanerEngineStrings(
        excluded: "Deine Ordner- und Dateitypregeln schließen es aus.",
        closed: "Cleaner sucht in diesem Ordner nie nach Dateien.",
        network: "Netzwerkordner werden nicht durchsucht.",
        readOnly: "Dieses Volume ist schreibgeschützt.",
        badFolder: "Dieser Eintrag kann nicht verwendet werden. Gib einen Pfad ein, der mit ~ oder / beginnt, oder einen Ordnernamen.",
        badType: "Gib einen Dateityp ein, etwa iso oder tar.gz.",
        unreadable: "Die Ordner- und Dateitypregeln können nicht gelesen werden. Nichts wird durchsucht oder bereinigt, bis du sie zurücksetzt.",
        scanAgain: "Suche erneut, um zu sehen, was die neuen Ordner und Typen ergänzen.",
        trashKept: "Der Papierkorb enthält etwas, das deine Regeln behalten, daher wird er nicht angeboten.",
        finderRefused: "Lusko darf den Finder nicht steuern. Erlaube es in den Systemeinstellungen unter Datenschutz & Sicherheit, Automation, oder leere den Papierkorb im Finder.")
    static let fr = LuskoCleanerEngineStrings(
        excluded: "Vos règles de dossiers et de types de fichiers l’excluent.",
        closed: "Cleaner ne cherche jamais de fichiers dans ce dossier.",
        network: "Les dossiers réseau ne sont pas examinés.",
        readOnly: "Ce disque est en lecture seule.",
        badFolder: "Cette entrée est inutilisable. Saisissez un chemin commençant par ~ ou /, ou un nom de dossier.",
        badType: "Saisissez un type de fichier, comme iso ou tar.gz.",
        unreadable: "Les règles de dossiers et de types de fichiers sont illisibles. Rien n’est examiné ni nettoyé tant que vous ne les réinitialisez pas.",
        scanAgain: "Relancez l’analyse pour voir ce qu’ajoutent les nouveaux dossiers et types.",
        trashKept: "La Corbeille contient un élément que vos règles conservent, elle n’est donc pas proposée.",
        finderRefused: "Lusko n’est pas autorisé à contrôler le Finder. Autorisez-le dans Réglages Système, Confidentialité et sécurité, Automatisation, ou videz la corbeille dans le Finder.")
    static let it = LuskoCleanerEngineStrings(
        excluded: "Le tue regole su cartelle e tipi di file lo escludono.",
        closed: "Cleaner non cerca mai file in questa cartella.",
        network: "Le cartelle di rete non vengono esaminate.",
        readOnly: "Questo disco è di sola lettura.",
        badFolder: "Questa voce non è utilizzabile. Digita un percorso che inizia con ~ o /, oppure il nome di una cartella.",
        badType: "Digita un tipo di file, come iso o tar.gz.",
        unreadable: "Impossibile leggere le regole su cartelle e tipi di file. Nulla viene esaminato o pulito finché non le reimposti.",
        scanAgain: "Ripeti la scansione per vedere cosa aggiungono le nuove cartelle e i nuovi tipi.",
        trashKept: "Il Cestino contiene qualcosa che le tue regole conservano, quindi non viene proposto.",
        finderRefused: "Lusko non è autorizzato a controllare il Finder. Consentilo in Impostazioni di Sistema, Privacy e sicurezza, Automazione, oppure svuota il Cestino dal Finder.")
    static let ja = LuskoCleanerEngineStrings(
        excluded: "フォルダとファイル形式のルールで除外されています。",
        closed: "Cleanerはこのフォルダ内のファイルを検索しません。",
        network: "ネットワークフォルダは検索されません。",
        readOnly: "このディスクは読み取り専用です。",
        badFolder: "この項目は使用できません。~ または / で始まるパスか、フォルダ名を1つ入力してください。",
        badType: "iso や tar.gz などのファイル形式を入力してください。",
        unreadable: "フォルダとファイル形式のルールを読み込めません。リセットするまで検索も削除も行いません。",
        scanAgain: "新しいフォルダと形式の結果を見るには、もう一度スキャンしてください。",
        trashKept: "ゴミ箱にルールで残す項目があるため、対象にしません。",
        finderRefused: "LuskoはFinderの操作を許可されていません。システム設定の「プライバシーとセキュリティ」→「オートメーション」で許可するか、Finderでゴミ箱を空にしてください。")
    static let ko = LuskoCleanerEngineStrings(
        excluded: "폴더 및 파일 유형 규칙에 따라 제외되었습니다.",
        closed: "Cleaner는 이 폴더에서 파일을 찾지 않습니다.",
        network: "네트워크 폴더는 검색하지 않습니다.",
        readOnly: "이 디스크는 읽기 전용입니다.",
        badFolder: "이 항목은 사용할 수 없습니다. ~ 또는 /로 시작하는 경로나 폴더 이름 하나를 입력하세요.",
        badType: "iso 또는 tar.gz 같은 파일 유형을 입력하세요.",
        unreadable: "폴더 및 파일 유형 규칙을 읽을 수 없습니다. 재설정할 때까지 아무것도 검색하거나 정리하지 않습니다.",
        scanAgain: "새 폴더와 유형의 결과를 보려면 다시 스캔하세요.",
        trashKept: "휴지통에 규칙으로 보관하는 항목이 있어 제안하지 않습니다.",
        finderRefused: "Lusko는 Finder를 제어할 권한이 없습니다. 시스템 설정의 개인정보 보호 및 보안, 자동화에서 허용하거나 Finder에서 휴지통을 비우세요.")
    static let uk = LuskoCleanerEngineStrings(
        excluded: "Його виключено вашими правилами папок і типів файлів.",
        closed: "Cleaner ніколи не шукає файли в цій папці.",
        network: "Мережеві папки не переглядаються.",
        readOnly: "Цей диск доступний лише для читання.",
        badFolder: "Цей запис не можна використати. Введіть шлях, що починається з ~ або /, чи назву однієї папки.",
        badType: "Введіть тип файлу, наприклад iso або tar.gz.",
        unreadable: "Не вдається прочитати правила папок і типів файлів. Нічого не переглядається й не очищується, доки ви їх не скинете.",
        scanAgain: "Скануйте ще раз, щоб побачити, що додають нові папки й типи.",
        trashKept: "У Кошику є те, що ваші правила зберігають, тому його не пропонують.",
        finderRefused: "Lusko не має дозволу керувати Finder. Дозвольте це в Системних параметрах, «Приватність і безпека», «Автоматизація», або спорожніть Смітник у Finder.")
    static let zhHans = LuskoCleanerEngineStrings(
        excluded: "你的文件夹和文件类型规则已将其排除。",
        closed: "Cleaner 从不在此文件夹中查找文件。",
        network: "不会查找网络文件夹。",
        readOnly: "此磁盘为只读。",
        badFolder: "无法使用此条目。请输入以 ~ 或 / 开头的路径，或一个文件夹名称。",
        badType: "请输入文件类型，例如 iso 或 tar.gz。",
        unreadable: "无法读取文件夹和文件类型规则。在你重置之前，不会查找或清理任何内容。",
        scanAgain: "重新扫描即可查看新文件夹和类型带来的结果。",
        trashKept: "废纸篓中含有规则要保留的内容，因此不提供清空。",
        finderRefused: "Lusko 未获准控制访达。请在“系统设置”的“隐私与安全性”“自动化”中允许，或在访达中清倒废纸篓。")
    static let zhTW = LuskoCleanerEngineStrings(
        excluded: "你的檔案夾與檔案類型規則已將其排除。",
        closed: "Cleaner 絕不在此檔案夾中尋找檔案。",
        network: "不會尋找網路檔案夾。",
        readOnly: "此磁碟為唯讀。",
        badFolder: "無法使用此項目。請輸入以 ~ 或 / 開頭的路徑，或一個檔案夾名稱。",
        badType: "請輸入檔案類型，例如 iso 或 tar.gz。",
        unreadable: "無法讀取檔案夾與檔案類型規則。在你重置之前，不會尋找或清理任何內容。",
        scanAgain: "重新掃描即可查看新檔案夾與類型帶來的結果。",
        trashKept: "垃圾桶中有規則要保留的內容，因此不提供清空。",
        finderRefused: "Lusko 未獲准控制 Finder。請在「系統設定」的「隱私權與安全性」「自動化」中允許，或在 Finder 中清空垃圾桶。")
    static let zhHK = LuskoCleanerEngineStrings(
        excluded: "你的資料夾及檔案類型規則已將其排除。",
        closed: "Cleaner 絕不在此資料夾中尋找檔案。",
        network: "不會尋找網絡資料夾。",
        readOnly: "此磁碟為唯讀。",
        badFolder: "無法使用此項目。請輸入以 ~ 或 / 開頭的路徑，或一個資料夾名稱。",
        badType: "請輸入檔案類型，例如 iso 或 tar.gz。",
        unreadable: "無法讀取資料夾及檔案類型規則。在你重設之前，不會尋找或清理任何內容。",
        scanAgain: "重新掃描即可查看新資料夾及類型帶來的結果。",
        trashKept: "垃圾桶中有規則要保留的內容，因此不提供清倒。",
        finderRefused: "Lusko 未獲准控制 Finder。請在「系統設定」的「隱私權與安全性」「自動化」中允許，或在 Finder 中清空垃圾桶。")
}
