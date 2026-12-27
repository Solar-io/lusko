// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Strings for the settings backup (export and import on the Advanced page).
/// Same contract as the other FeatureStrings structs: memberwise init in
/// declaration order, one static per language, all in this file.
struct BackupFeatureStrings {
    let title: String
    let description: String
    let exportButton: String
    let importButton: String
    let exported: String
    let exportFailed: String
    let importConfirmTitle: String
    let importConfirmBody: String
    let importMissingIslandBody: String
    let importAction: String
    let invalidFile: String
}

extension FeatureStrings {
    static func backup(_ language: AppLanguage) -> BackupFeatureStrings { LuskoBranding.feature(unbrandedBackup(language), language) }; static func unbrandedBackup(_ language: AppLanguage) -> BackupFeatureStrings { // LUSKO: rename, docs/lusko/BRANDING.md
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

extension BackupFeatureStrings {
    static let ko = BackupFeatureStrings(
        title: "백업",
        description: "설정을 다른 Mac으로 옮기세요. 모든 환경설정을 파일로 내보낸 뒤 그곳에서 가져올 수 있습니다. 빠른 메모의 텍스트와 클립보드 텍스트는 파일에 함께 저장됩니다. 클립보드의 이미지와 파일, 선반 항목 및 시스템 권한은 파일에 담기지 않습니다. 회의록과 전사문도 함께 저장되며 녹음은 저장되지 않습니다.",
        exportButton: "설정 내보내기…",
        importButton: "설정 가져오기…",
        exported: "백업을 저장했습니다",
        exportFailed: "백업을 저장하지 못했습니다.",
        importConfirmTitle: "이 설정을 가져올까요?",
        importConfirmBody: "현재 설정이 파일의 설정으로 바뀌고 앱이 다시 시작됩니다. 이 Mac의 다른 항목은 변경되지 않습니다.",
        importMissingIslandBody: "이 백업에는 Dynamic Island 설정이 없습니다. 이 Mac의 해당 설정은 유지됩니다. 다른 Mac의 설정을 복사하려면 Vorssaint 3.4 이상에서 다시 내보내세요. 나머지 설정을 가져온 뒤 앱이 다시 시작됩니다.",
        importAction: "가져오고 다시 시작",
        invalidFile: "이 파일은 유효한 Vorssaint 백업이 아닙니다."
    )
    static let uk = BackupFeatureStrings(
        title: "Резервна копія",
        description: "Перенесіть свої налаштування на інший Mac: експортуйте всі параметри у файл та імпортуйте їх там. Нотатки Нотатника та текст із буфера обміну входять у файл. Зображення й файли з буфера, елементи Полиці та системні дозволи до файлу не потрапляють. Нотатки та розшифровки зустрічей також входять у файл, а записи ні.",
        exportButton: "Експортувати налаштування…",
        importButton: "Імпортувати налаштування…",
        exported: "Резервну копію збережено",
        exportFailed: "Не вдалося зберегти резервну копію.",
        importConfirmTitle: "Імпортувати ці налаштування?",
        importConfirmBody: "Ваші поточні налаштування замінюються файлом, і програма перезапускається. Нічого іншого на цьому Mac не зачіпається.",
        importMissingIslandBody: "У цій резервній копії немає налаштувань Dynamic Island. Налаштування на цьому Mac залишаться без змін. Щоб перенести їх з іншого Mac, експортуйте копію з Vorssaint 3.4 або новішої версії. Решту налаштувань буде імпортовано, а програму перезапущено.",
        importAction: "Імпортувати та перезапустити",
        invalidFile: "Цей файл не є коректною резервною копією Vorssaint."
    )
}

extension BackupFeatureStrings {
    static let enUS = BackupFeatureStrings(
        title: "Backup",
        description: "Take your setup to another Mac: export every preference to a file and import it there. Your Scratchpad notes and clipboard text are saved in the file too. Clipboard images and files, Shelf items and system permissions are not. Meeting notes and transcripts are in it too; meeting recordings are not.",
        exportButton: "Export settings…",
        importButton: "Import settings…",
        exported: "Backup saved",
        exportFailed: "Could not save the backup.",
        importConfirmTitle: "Import these settings?",
        importConfirmBody: "Your current settings are replaced by the file’s and the app restarts. Nothing else on this Mac is touched.",
        importMissingIslandBody: "This backup has no Dynamic Island settings. This Mac’s island settings will be kept. Re-export with Vorssaint 3.4 or newer on the other Mac to copy them. Other settings will be imported and the app will restart.",
        importAction: "Import and restart",
        invalidFile: "This file is not a valid Vorssaint backup."
    )

    static let ptBR = BackupFeatureStrings(
        title: "Backup",
        description: "Leve sua configuração para outro Mac: exporte todas as preferências para um arquivo e importe lá. O texto das suas notas no Rascunho e o texto da área de transferência também vão no arquivo. Imagens e arquivos da área de transferência, itens da área temporária e permissões do sistema não vão. As notas e transcrições de reuniões também vão; as gravações não.",
        exportButton: "Exportar configurações…",
        importButton: "Importar configurações…",
        exported: "Backup salvo",
        exportFailed: "Não foi possível salvar o backup.",
        importConfirmTitle: "Importar estas configurações?",
        importConfirmBody: "As configurações atuais são substituídas pelas do arquivo e o app reinicia. Nada mais neste Mac é alterado.",
        importMissingIslandBody: "Este backup não contém configurações da Dynamic Island. As configurações dela neste Mac serão mantidas. Para copiá-las do outro Mac, exporte novamente com o Vorssaint 3.4 ou mais recente. As demais configurações serão importadas e o app reiniciará.",
        importAction: "Importar e reiniciar",
        invalidFile: "Este arquivo não é um backup válido do Vorssaint."
    )

    static let ru = BackupFeatureStrings(
        title: "Резервная копия",
        description: "Перенесите настройки на другой Mac: экспортируйте все параметры в файл и импортируйте его там. Текст заметок в Черновике и текст из буфера обмена тоже сохраняются в файле. Изображения и файлы из буфера, объекты полки и системные разрешения в файл не попадают. Заметки и расшифровки встреч тоже сохраняются, а записи нет.",
        exportButton: "Экспортировать настройки…",
        importButton: "Импортировать настройки…",
        exported: "Копия сохранена",
        exportFailed: "Не удалось сохранить копию.",
        importConfirmTitle: "Импортировать эти настройки?",
        importConfirmBody: "Текущие настройки заменяются настройками из файла, и приложение перезапускается. Больше ничего на этом Mac не меняется.",
        importMissingIslandBody: "В этой копии нет настроек Dynamic Island. Настройки на этом Mac сохранятся. Чтобы перенести их с другого Mac, экспортируйте копию из Vorssaint 3.4 или новее. Остальные настройки будут импортированы, затем приложение перезапустится.",
        importAction: "Импортировать и перезапустить",
        invalidFile: "Этот файл не является корректной резервной копией Vorssaint."
    )

    static let es = BackupFeatureStrings(
        title: "Copia de seguridad",
        description: "Lleva tu configuración a otro Mac: exporta todas las preferencias a un archivo e impórtalo allí. El texto de las notas de Borrador y el texto del portapapeles también se guardan en el archivo. Las imágenes y los archivos del portapapeles, los elementos del estante y los permisos del sistema no. Las notas y transcripciones de reuniones también se guardan; las grabaciones no.",
        exportButton: "Exportar ajustes…",
        importButton: "Importar ajustes…",
        exported: "Copia guardada",
        exportFailed: "No se pudo guardar la copia.",
        importConfirmTitle: "¿Importar estos ajustes?",
        importConfirmBody: "Los ajustes actuales se sustituyen por los del archivo y la app se reinicia. Nada más cambia en este Mac.",
        importMissingIslandBody: "Esta copia no contiene ajustes de Dynamic Island. Se conservarán los ajustes de esta Mac. Para copiarlos desde la otra Mac, exporta de nuevo con Vorssaint 3.4 o posterior. Se importarán los demás ajustes y la app se reiniciará.",
        importAction: "Importar y reiniciar",
        invalidFile: "Este archivo no es una copia de seguridad válida de Vorssaint."
    )

    static let de = BackupFeatureStrings(
        title: "Backup",
        description: "Nimm deine Einrichtung mit auf einen anderen Mac: exportiere alle Einstellungen in eine Datei und importiere sie dort. Der Text deiner Notizen im Schmierzettel und der Text aus der Zwischenablage werden mit in der Datei gespeichert. Bilder und Dateien aus der Zwischenablage, Ablage-Objekte und Systemberechtigungen nicht. Besprechungsnotizen und Transkripte sind auch dabei, Aufnahmen nicht.",
        exportButton: "Einstellungen exportieren…",
        importButton: "Einstellungen importieren…",
        exported: "Backup gesichert",
        exportFailed: "Backup konnte nicht gesichert werden.",
        importConfirmTitle: "Diese Einstellungen importieren?",
        importConfirmBody: "Die aktuellen Einstellungen werden durch die der Datei ersetzt und die App startet neu. Sonst ändert sich auf diesem Mac nichts.",
        importMissingIslandBody: "Dieses Backup enthält keine Dynamic-Island-Einstellungen. Die Einstellungen auf diesem Mac bleiben erhalten. Um sie vom anderen Mac zu übernehmen, exportiere erneut mit Vorssaint 3.4 oder neuer. Die übrigen Einstellungen werden importiert und die App startet neu.",
        importAction: "Importieren und neu starten",
        invalidFile: "Diese Datei ist kein gültiges Vorssaint-Backup."
    )

    static let fr = BackupFeatureStrings(
        title: "Sauvegarde",
        description: "Emportez votre configuration sur un autre Mac\u{00A0}: exportez toutes les préférences dans un fichier et importez-le là-bas. Le texte de vos notes dans Brouillon et le texte du presse-papiers sont aussi enregistrés dans le fichier. Les images et fichiers du presse-papiers, les éléments de l’étagère et les autorisations système ne le sont pas. Les notes et transcriptions de réunions y sont aussi, pas les enregistrements.",
        exportButton: "Exporter les réglages…",
        importButton: "Importer les réglages…",
        exported: "Sauvegarde enregistrée",
        exportFailed: "Impossible d’enregistrer la sauvegarde.",
        importConfirmTitle: "Importer ces réglages\u{00A0}?",
        importConfirmBody: "Les réglages actuels sont remplacés par ceux du fichier et l’app redémarre. Rien d’autre ne change sur ce Mac.",
        importMissingIslandBody: "Cette sauvegarde ne contient aucun réglage de Dynamic Island. Les réglages de ce Mac seront conservés. Pour les copier depuis l’autre Mac, exportez à nouveau avec Vorssaint 3.4 ou une version ultérieure. Les autres réglages seront importés, puis l’app redémarrera.",
        importAction: "Importer et redémarrer",
        invalidFile: "Ce fichier n’est pas une sauvegarde Vorssaint valide."
    )

    static let it = BackupFeatureStrings(
        title: "Backup",
        description: "Porta la tua configurazione su un altro Mac: esporta tutte le preferenze in un file e importalo lì. Nel file vengono salvati anche il testo delle note in Bozza e il testo degli appunti. Le immagini e i file degli appunti, gli elementi della mensola e i permessi di sistema no. Ci sono anche note e trascrizioni delle riunioni, non le registrazioni.",
        exportButton: "Esporta impostazioni…",
        importButton: "Importa impostazioni…",
        exported: "Backup salvato",
        exportFailed: "Impossibile salvare il backup.",
        importConfirmTitle: "Importare queste impostazioni?",
        importConfirmBody: "Le impostazioni attuali vengono sostituite da quelle del file e l’app si riavvia. Nient’altro cambia su questo Mac.",
        importMissingIslandBody: "Questo backup non contiene le impostazioni di Dynamic Island. Quelle su questo Mac verranno mantenute. Per copiarle dall’altro Mac, esporta di nuovo con Vorssaint 3.4 o successivo. Le altre impostazioni verranno importate e l’app si riavvierà.",
        importAction: "Importa e riavvia",
        invalidFile: "Questo file non è un backup Vorssaint valido."
    )

    static let ja = BackupFeatureStrings(
        title: "バックアップ",
        description: "設定を別のMacへ。すべての環境設定をファイルに書き出し、そちらで読み込みます。クイックメモの本文とクリップボードのテキストもファイルに保存されます。クリップボードの画像とファイル、シェルフの項目、システム権限は含まれません。会議のメモと文字起こしも保存されます。録音は含まれません。",
        exportButton: "設定を書き出す…",
        importButton: "設定を読み込む…",
        exported: "バックアップを保存しました",
        exportFailed: "バックアップを保存できませんでした。",
        importConfirmTitle: "この設定を読み込みますか?",
        importConfirmBody: "現在の設定はファイルの内容に置き換えられ、アプリが再起動します。このMacのほかの部分は変わりません。",
        importMissingIslandBody: "このバックアップにはDynamic Islandの設定がありません。このMacの設定は維持されます。別のMacからコピーするには、Vorssaint 3.4以降で再度書き出してください。その他の設定を読み込んだ後、アプリが再起動します。",
        importAction: "読み込んで再起動",
        invalidFile: "このファイルは有効なVorssaintのバックアップではありません。"
    )

    static let zhHans = BackupFeatureStrings(
        title: "备份",
        description: "把你的配置带到另一台 Mac：将所有偏好设置导出为文件并在那里导入。草稿板里的笔记文本和剪贴板文本也会保存在文件中。剪贴板图片和文件、暂存架项目和系统权限不会保存。会议笔记和转录文本也会保存，录音不会。",
        exportButton: "导出设置…",
        importButton: "导入设置…",
        exported: "备份已存储",
        exportFailed: "无法存储备份。",
        importConfirmTitle: "导入这些设置？",
        importConfirmBody: "当前设置将被文件中的设置替换，App 会重启。这台 Mac 上的其他内容不受影响。",
        importMissingIslandBody: "此备份不包含 Dynamic Island 设置。这台 Mac 上的相关设置将保留。要从另一台 Mac 复制这些设置，请使用 Vorssaint 3.4 或更新版本重新导出。其他设置将被导入，然后 App 会重启。",
        importAction: "导入并重启",
        invalidFile: "该文件不是有效的 Vorssaint 备份。"
    )

    static let zhTW = BackupFeatureStrings(
        title: "備份",
        description: "把你的設定帶到另一台 Mac:將所有偏好設定匯出為檔案並在那裡匯入。草稿板中的筆記文字和剪貼板文字也會儲存在檔案中。剪貼板圖片和檔案、暫存架項目和系統權限不會儲存。會議筆記和逐字稿也會儲存，錄音不會。",
        exportButton: "匯出設定…",
        importButton: "匯入設定…",
        exported: "備份已儲存",
        exportFailed: "無法儲存備份。",
        importConfirmTitle: "匯入這些設定?",
        importConfirmBody: "目前設定將被檔案中的設定取代,App 會重新啟動。這台 Mac 上的其他內容不受影響。",
        importMissingIslandBody: "此備份不包含 Dynamic Island 設定。這台 Mac 上的相關設定會保留。若要從另一台 Mac 複製這些設定,請使用 Vorssaint 3.4 或較新版本重新匯出。其他設定會匯入,然後 App 會重新啟動。",
        importAction: "匯入並重新啟動",
        invalidFile: "此檔案不是有效的 Vorssaint 備份。"
    )

    static let zhHK = BackupFeatureStrings(
        title: "備份",
        description: "把你的設定帶到另一台 Mac:將所有偏好設定匯出為檔案並在那裡匯入。草稿板入面嘅筆記文字同剪貼板文字亦會儲存喺檔案入面。剪貼板圖片同檔案、暫存架項目同系統權限唔會儲存。會議筆記同逐字稿亦會儲存，錄音唔會。",
        exportButton: "匯出設定…",
        importButton: "匯入設定…",
        exported: "備份已儲存",
        exportFailed: "儲存唔到備份。",
        importConfirmTitle: "匯入這些設定?",
        importConfirmBody: "目前設定將被檔案中的設定取代,App 會重新啟動。這台 Mac 上的其他內容不受影響。",
        importMissingIslandBody: "呢份備份冇 Dynamic Island 設定。呢部 Mac 上嘅相關設定會保留。想從另一部 Mac 複製呢啲設定,請用 Vorssaint 3.4 或更新版本重新匯出。其他設定會匯入,之後 App 會重新啟動。",
        importAction: "匯入並重新啟動",
        invalidFile: "此檔案不是有效嘅 Vorssaint 備份。"
    )
}
