// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct SuperKeyStrings {
    let pageTitle: String
    let hubDescription: String
    let enableToggle: String
    let enableCaption: String
    let modifierKeysNote: String
    let sourceKey: String
    let capsLockKey: String
    let rightKeyFormat: String
    let holdHint: String
    let soloSection: String
    let soloCaption: String
    let soloNothing: String
    let soloCapsLock: String
    let soloEscape: String
    let activeNow: String
    let panelCaptionFormat: String
    let manageButton: String
    let soloInputSource: String
    let mappingForeignMapping: String
    let mappingSystemRefused: String
    let keyboardTapRefused: String
    let keyboardTapNeedsInputMonitoring: String // LUSKO: the other reason the tap is refused

    /// What to show when the key mapping was refused. Every refusal names one
    /// thing to change; none of them is visible in the key itself.
    func mappingFailure(_ failure: SuperKeyMappingFailure) -> String {
        switch failure {
        case .foreignMapping: return mappingForeignMapping
        case .systemRefused: return mappingSystemRefused
        case .keyboardTapRefused: return keyboardTapRefused
        case .keyboardTapNeedsInputMonitoring: return keyboardTapNeedsInputMonitoring // LUSKO
        }
    }
}

extension FeatureStrings {
    static func superKey(_ language: AppLanguage) -> SuperKeyStrings { LuskoBranding.feature(unbrandedSuperKey(language), language) }; static func unbrandedSuperKey(_ language: AppLanguage) -> SuperKeyStrings { // LUSKO: rename, docs/lusko/BRANDING.md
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

extension SuperKeyStrings {
    func sourceLabel(_ source: SuperKeySource) -> String {
        guard let symbol = source.symbol else { return capsLockKey }
        return String(format: rightKeyFormat, symbol)
    }

    static let enUS = SuperKeyStrings(
        pageTitle: "Super key",
        hubDescription: "Turns one key into the modifier combination you choose.",
        enableToggle: "Use this key as the super key",
        enableCaption: "Hold it and press any key. Choose one or more modifiers below.",
        modifierKeysNote: "Keep this key set to its default action in System Settings › Keyboard › Modifier Keys.",
        sourceKey: "Key to hold",
        capsLockKey: "Caps Lock",
        rightKeyFormat: "Right %@",
        holdHint: "Hold",
        soloSection: "A tap on its own",
        soloCaption: "What a quick tap does when no other key is pressed.",
        soloNothing: "Nothing",
        soloCapsLock: "Turn capitals on and off",
        soloEscape: "Press Escape",
        activeNow: "Working now",
        panelCaptionFormat: "%1$@ holds %2$@.",
        manageButton: "Set up…",
        soloInputSource: "Switch input source; hold for Caps Lock",
        mappingForeignMapping: "Another app’s key mapping uses the selected key. Remove it in that app: quitting it is not enough.",
        mappingSystemRefused: "macOS refused the key mapping. Reconnect the keyboard or restart the Mac, then switch this on again.",
        keyboardTapRefused: "macOS reports Accessibility as allowed for Vorssaint but still refused the keyboard tap, which can happen after an update. In System Settings › Privacy & Security › Accessibility, remove Vorssaint with the minus button, add it again, then quit and reopen Vorssaint.",
        keyboardTapNeedsInputMonitoring: "macOS would not let Vorssaint watch the keyboard because Input Monitoring is not allowed for it. Turn Vorssaint on in System Settings › Privacy & Security › Input Monitoring, then quit and reopen Vorssaint."
    )

    static let ptBR = SuperKeyStrings(
        pageTitle: "Tecla super",
        hubDescription: "Transforma uma tecla na combinação de modificadores que você escolher.",
        enableToggle: "Usar esta tecla como tecla super",
        enableCaption: "Segure e aperte qualquer tecla. Escolha um ou mais modificadores abaixo.",
        modifierKeysNote: "Mantenha esta tecla com a ação padrão em Ajustes do Sistema › Teclado › Teclas Modificadoras.",
        sourceKey: "Tecla para segurar",
        capsLockKey: "Caps Lock",
        rightKeyFormat: "Direita %@",
        holdHint: "Segure",
        soloSection: "Um toque sozinho",
        soloCaption: "O que um toque rápido faz quando nenhuma outra tecla é apertada.",
        soloNothing: "Nada",
        soloCapsLock: "Liga e desliga as maiúsculas",
        soloEscape: "Aperta Escape",
        activeNow: "Funcionando agora",
        panelCaptionFormat: "%1$@ segura %2$@.",
        manageButton: "Configurar…",
        soloInputSource: "Trocar fonte de entrada; segure para Caps Lock",
        mappingForeignMapping: "O mapeamento de outro app usa a tecla selecionada. Remova-o naquele app: sair dele não basta.",
        mappingSystemRefused: "O macOS recusou o mapeamento de teclas. Reconecte o teclado ou reinicie o Mac e ligue isto de novo.",
        keyboardTapRefused: "O macOS informa que a Acessibilidade está permitida para o Vorssaint, mas mesmo assim recusou a captura do teclado, o que pode acontecer após uma atualização. Em Ajustes do Sistema › Privacidade e Segurança › Acessibilidade, remova o Vorssaint com o botão de menos, adicione-o de novo e depois encerre e reabra o Vorssaint.",
        keyboardTapNeedsInputMonitoring: "O macOS não deixou o Vorssaint observar o teclado porque o Monitoramento de Entrada não está permitido para ele. Ligue o Vorssaint em Ajustes do Sistema › Privacidade e Segurança › Monitoramento de Entrada e depois encerre e reabra o Vorssaint."
    )

    static let ru = SuperKeyStrings(
        pageTitle: "Суперклавиша",
        hubDescription: "Превращает одну клавишу в выбранное сочетание клавиш-модификаторов.",
        enableToggle: "Использовать эту клавишу как суперклавишу",
        enableCaption: "Удерживайте её и нажмите любую клавишу. Выберите ниже один или несколько модификаторов.",
        modifierKeysNote: "Оставьте для этой клавиши действие по умолчанию в Системных настройках › Клавиатура › Клавиши-модификаторы.",
        sourceKey: "Клавиша для удержания",
        capsLockKey: "Caps Lock",
        rightKeyFormat: "Правая %@",
        holdHint: "Удерживайте",
        soloSection: "Одиночное нажатие",
        soloCaption: "Что делает быстрое нажатие, если других клавиш не было.",
        soloNothing: "Ничего",
        soloCapsLock: "Включает и выключает заглавные",
        soloEscape: "Нажимает Escape",
        activeNow: "Работает",
        panelCaptionFormat: "%1$@ удерживает %2$@.",
        manageButton: "Настроить…",
        soloInputSource: "Сменить источник ввода; удерживать для Caps Lock",
        mappingForeignMapping: "Другая программа переназначила выбранную клавишу. Удалите назначение в той программе: завершить её недостаточно.",
        mappingSystemRefused: "macOS отклонил переназначение клавиш. Переподключите клавиатуру или перезапустите Mac и включите это снова.",
        keyboardTapRefused: "macOS сообщает, что Vorssaint разрешён Универсальный доступ, но всё равно отклонил перехват клавиатуры. Такое бывает после обновления. В Системных настройках › Конфиденциальность и безопасность › Универсальный доступ удалите Vorssaint кнопкой «минус», добавьте его снова, затем завершите и снова откройте Vorssaint.",
        keyboardTapNeedsInputMonitoring: "macOS не разрешил Vorssaint следить за клавиатурой, потому что для него не разрешён Мониторинг ввода. Включите Vorssaint в Системных настройках › Конфиденциальность и безопасность › Мониторинг ввода, затем завершите и снова откройте Vorssaint."
    )

    static let es = SuperKeyStrings(
        pageTitle: "Tecla súper",
        hubDescription: "Convierte una tecla en la combinación de modificadores que elijas.",
        enableToggle: "Usar esta tecla como tecla súper",
        enableCaption: "Mantenla pulsada y pulsa cualquier tecla. Elige uno o más modificadores abajo.",
        modifierKeysNote: "Mantén esta tecla con su acción predeterminada en Ajustes del Sistema › Teclado › Teclas de modificación.",
        sourceKey: "Tecla que mantener pulsada",
        capsLockKey: "Bloq Mayús",
        rightKeyFormat: "Derecha %@",
        holdHint: "Mantén",
        soloSection: "Un toque suelto",
        soloCaption: "Qué hace un toque rápido cuando no se pulsa ninguna otra tecla.",
        soloNothing: "Nada",
        soloCapsLock: "Activa y desactiva las mayúsculas",
        soloEscape: "Pulsa Escape",
        activeNow: "Funcionando ahora",
        panelCaptionFormat: "%1$@ mantiene %2$@.",
        manageButton: "Configurar…",
        soloInputSource: "Cambiar fuente de entrada; mantener para Bloq Mayús",
        mappingForeignMapping: "La reasignación de otra app usa la tecla seleccionada. Elimínala en esa app: salir de ella no basta.",
        mappingSystemRefused: "macOS rechazó la reasignación de teclas. Vuelve a conectar el teclado o reinicia el Mac y activa esto de nuevo.",
        keyboardTapRefused: "macOS indica que Vorssaint tiene permiso de Accesibilidad, pero aun así rechazó la captura del teclado, algo que puede ocurrir tras una actualización. En Ajustes del Sistema › Privacidad y seguridad › Accesibilidad, quita Vorssaint con el botón menos, vuelve a añadirlo y después sal de Vorssaint y ábrelo de nuevo.",
        keyboardTapNeedsInputMonitoring: "macOS no dejó que Vorssaint vigilara el teclado porque no tiene permiso de Monitorización de entrada. Activa Vorssaint en Ajustes del Sistema › Privacidad y seguridad › Monitorización de entrada y después sal de Vorssaint y ábrelo de nuevo."
    )

    static let de = SuperKeyStrings(
        pageTitle: "Supertaste",
        hubDescription: "Macht eine Taste zu deiner gewählten Sondertastenkombination.",
        enableToggle: "Diese Taste als Supertaste verwenden",
        enableCaption: "Halte sie und drücke eine beliebige Taste. Wähle unten eine oder mehrere Sondertasten.",
        modifierKeysNote: "Lass für diese Taste unter Systemeinstellungen › Tastatur › Sondertasten die Standardaktion eingestellt.",
        sourceKey: "Zu haltende Taste",
        capsLockKey: "Feststelltaste",
        rightKeyFormat: "Rechte %@",
        holdHint: "Halten",
        soloSection: "Ein einzelner Tastendruck",
        soloCaption: "Was ein kurzer Druck bewirkt, wenn keine andere Taste dabei ist.",
        soloNothing: "Nichts",
        soloCapsLock: "Großbuchstaben ein und aus",
        soloEscape: "Drückt Escape",
        activeNow: "Läuft gerade",
        panelCaptionFormat: "%1$@ hält %2$@.",
        manageButton: "Einrichten…",
        soloInputSource: "Eingabequelle wechseln; für Feststelltaste halten",
        mappingForeignMapping: "Die Tastenbelegung einer anderen App verwendet die ausgewählte Taste. Entferne sie in dieser App: Beenden reicht nicht.",
        mappingSystemRefused: "macOS hat die Tastenbelegung abgelehnt. Schließe die Tastatur neu an oder starte den Mac neu und schalte dies wieder ein.",
        keyboardTapRefused: "Laut macOS sind die Bedienungshilfen für Vorssaint erlaubt, trotzdem wurde der Tastaturzugriff abgelehnt. Das kann nach einem Update passieren. Entferne Vorssaint unter Systemeinstellungen › Datenschutz & Sicherheit › Bedienungshilfen mit der Minus-Taste, füge es wieder hinzu, beende Vorssaint und öffne es erneut.",
        keyboardTapNeedsInputMonitoring: "macOS hat Vorssaint nicht erlaubt, die Tastatur zu beobachten, weil die Eingabeüberwachung dafür nicht freigegeben ist. Aktiviere Vorssaint unter Systemeinstellungen › Datenschutz & Sicherheit › Eingabeüberwachung, beende Vorssaint und öffne es erneut."
    )

    static let fr = SuperKeyStrings(
        pageTitle: "Touche super",
        hubDescription: "Transforme une touche en la combinaison de modificateurs de votre choix.",
        enableToggle: "Utiliser cette touche comme touche Super",
        enableCaption: "Maintenez-la et appuyez sur n’importe quelle touche. Choisissez un ou plusieurs modificateurs ci-dessous.",
        modifierKeysNote: "Conservez l’action par défaut de cette touche dans Réglages Système › Clavier › Touches de modification.",
        sourceKey: "Touche à maintenir",
        capsLockKey: "Verr. Maj",
        rightKeyFormat: "%@ droite",
        holdHint: "Maintenez",
        soloSection: "Un appui seul",
        soloCaption: "Ce que fait un appui rapide quand aucune autre touche n’est pressée.",
        soloNothing: "Rien",
        soloCapsLock: "Active et désactive les majuscules",
        soloEscape: "Appuie sur Échap",
        activeNow: "Actif maintenant",
        panelCaptionFormat: "%1$@ maintient %2$@.",
        manageButton: "Configurer…",
        soloInputSource: "Changer de source d’entrée\u{00A0}; maintenir pour Verr. Maj",
        mappingForeignMapping: "Le remappage d’une autre app utilise la touche sélectionnée. Supprimez-le dans cette app\u{00A0}: la quitter ne suffit pas.",
        mappingSystemRefused: "macOS a refusé le remappage. Rebranchez le clavier ou redémarrez le Mac, puis réactivez ceci.",
        keyboardTapRefused: "macOS indique que l’Accessibilité est autorisée pour Vorssaint, mais a tout de même refusé l’interception du clavier, ce qui peut arriver après une mise à jour. Dans Réglages Système › Confidentialité et sécurité › Accessibilité, retirez Vorssaint avec le bouton moins, ajoutez-le de nouveau, puis quittez et rouvrez Vorssaint.",
        keyboardTapNeedsInputMonitoring: "macOS n’a pas autorisé Vorssaint à surveiller le clavier, car la Surveillance de l’entrée ne lui est pas accordée. Activez Vorssaint dans Réglages Système › Confidentialité et sécurité › Surveillance de l’entrée, puis quittez et rouvrez Vorssaint."
    )

    static let it = SuperKeyStrings(
        pageTitle: "Tasto super",
        hubDescription: "Trasforma un tasto nella combinazione di modificatori che scegli.",
        enableToggle: "Usa questo tasto come tasto Super",
        enableCaption: "Tienilo premuto e premi un tasto qualsiasi. Scegli uno o più modificatori qui sotto.",
        modifierKeysNote: "Mantieni l’azione predefinita per questo tasto in Impostazioni di Sistema › Tastiera › Tasti modificatori.",
        sourceKey: "Tasto da tenere premuto",
        capsLockKey: "Blocco Maiuscole",
        rightKeyFormat: "%@ destro",
        holdHint: "Tieni premuto",
        soloSection: "Un tocco da solo",
        soloCaption: "Cosa fa un tocco veloce quando non premi nessun altro tasto.",
        soloNothing: "Niente",
        soloCapsLock: "Attiva e disattiva le maiuscole",
        soloEscape: "Preme Escape",
        activeNow: "Attivo ora",
        panelCaptionFormat: "%1$@ tiene premuti %2$@.",
        manageButton: "Configura…",
        soloInputSource: "Cambia sorgente di input; tieni premuto per Blocco Maiuscole",
        mappingForeignMapping: "La rimappatura di un’altra app usa il tasto selezionato. Rimuovila in quell’app: chiuderla non basta.",
        mappingSystemRefused: "macOS ha rifiutato la rimappatura. Ricollega la tastiera o riavvia il Mac, poi riattiva questa funzione.",
        keyboardTapRefused: "macOS segnala che Accessibilità è consentita per Vorssaint, ma ha comunque rifiutato l’intercettazione della tastiera: può succedere dopo un aggiornamento. In Impostazioni di Sistema › Privacy e sicurezza › Accessibilità, rimuovi Vorssaint con il pulsante meno, aggiungilo di nuovo, poi esci da Vorssaint e riaprilo.",
        keyboardTapNeedsInputMonitoring: "macOS non ha permesso a Vorssaint di osservare la tastiera perché il Monitoraggio input non è consentito. Attiva Vorssaint in Impostazioni di Sistema › Privacy e sicurezza › Monitoraggio input, poi esci da Vorssaint e riaprilo."
    )

    static let ja = SuperKeyStrings(
        pageTitle: "スーパーキー",
        hubDescription: "1つのキーを選んだ修飾キーの組み合わせに変えます。",
        enableToggle: "このキーをスーパーキーとして使う",
        enableCaption: "押したまま好きなキーを押してください。下から1つ以上の修飾キーを選びます。",
        modifierKeysNote: "システム設定 › キーボード › 修飾キーで、このキーをデフォルトの動作にしてください。",
        sourceKey: "長押しするキー",
        capsLockKey: "Caps Lock",
        rightKeyFormat: "右%@",
        holdHint: "押したまま",
        soloSection: "単独で押したとき",
        soloCaption: "ほかのキーを押さずに軽く押したときの動作です。",
        soloNothing: "何もしない",
        soloCapsLock: "大文字を切り替える",
        soloEscape: "Escape を押す",
        activeNow: "動作中",
        panelCaptionFormat: "%1$@ が %2$@ を押した状態にします。",
        manageButton: "設定…",
        soloInputSource: "入力ソースを切り替え（長押しで Caps Lock）",
        mappingForeignMapping: "他のアプリのキー割り当てが選択したキーを使っています。そのアプリで割り当てを削除してください。終了するだけでは残ります。",
        mappingSystemRefused: "macOS がキー割り当てを受け付けませんでした。キーボードを接続し直すか Mac を再起動してから、もう一度オンにしてください。",
        keyboardTapRefused: "macOS 上では Vorssaint のアクセシビリティは許可されていますが、キーボードの監視は拒否されました。アップデート後に起こることがあります。システム設定 › プライバシーとセキュリティ › アクセシビリティで、マイナスボタンで Vorssaint を削除してから追加し直し、Vorssaint を終了してもう一度開いてください。",
        keyboardTapNeedsInputMonitoring: "入力監視が許可されていないため、macOS は Vorssaint にキーボードの監視を許可しませんでした。システム設定 › プライバシーとセキュリティ › 入力監視で Vorssaint をオンにしてから、Vorssaint を終了してもう一度開いてください。"
    )

    static let ko = SuperKeyStrings(
        pageTitle: "슈퍼 키",
        hubDescription: "키 하나를 선택한 조합 키 묶음으로 바꿉니다.",
        enableToggle: "이 키를 슈퍼 키로 사용",
        enableCaption: "누른 채로 아무 키나 누르세요. 아래에서 조합 키를 하나 이상 선택하세요.",
        modifierKeysNote: "시스템 설정 › 키보드 › 보조 키에서 이 키를 기본 동작으로 유지하세요.",
        sourceKey: "길게 누를 키",
        capsLockKey: "Caps Lock",
        rightKeyFormat: "오른쪽 %@",
        holdHint: "누른 채로",
        soloSection: "혼자 눌렀을 때",
        soloCaption: "다른 키 없이 가볍게 눌렀을 때의 동작입니다.",
        soloNothing: "아무 동작 없음",
        soloCapsLock: "대문자 켜고 끄기",
        soloEscape: "Escape 누르기",
        activeNow: "지금 작동 중",
        panelCaptionFormat: "%1$@이(가) %2$@를 누른 상태로 만듭니다.",
        manageButton: "설정…",
        soloInputSource: "입력 소스 전환(길게 눌러 Caps Lock)",
        mappingForeignMapping: "다른 앱의 키 매핑이 선택한 키를 사용하고 있습니다. 그 앱에서 매핑을 지우세요. 종료만으로는 사라지지 않습니다.",
        mappingSystemRefused: "macOS가 키 매핑을 거부했습니다. 키보드를 다시 연결하거나 Mac을 재시동한 뒤 이 기능을 켜세요.",
        keyboardTapRefused: "macOS에는 Vorssaint의 손쉬운 사용이 허용된 것으로 되어 있지만 키보드 감시는 거부되었습니다. 업데이트 후에 발생할 수 있습니다. 시스템 설정 › 개인정보 보호 및 보안 › 손쉬운 사용에서 빼기 버튼으로 Vorssaint를 제거하고 다시 추가한 다음, Vorssaint를 종료했다가 다시 여세요.",
        keyboardTapNeedsInputMonitoring: "입력 모니터링이 허용되지 않아 macOS가 Vorssaint의 키보드 감시를 허용하지 않았습니다. 시스템 설정 › 개인정보 보호 및 보안 › 입력 모니터링에서 Vorssaint를 켠 다음, Vorssaint를 종료했다가 다시 여세요."
    )

    static let zhHans = SuperKeyStrings(
        pageTitle: "超级键",
        hubDescription: "把一个按键变成你选择的修饰键组合。",
        enableToggle: "将此键用作超级键",
        enableCaption: "按住它再按任意键。请在下方选择一个或多个修饰键。",
        modifierKeysNote: "请在系统设置 › 键盘 › 修饰键中将此按键保留为默认操作。",
        sourceKey: "要按住的按键",
        capsLockKey: "大写锁定",
        rightKeyFormat: "右侧%@",
        holdHint: "按住",
        soloSection: "单独轻按",
        soloCaption: "没有按下其他键时，轻按一下会做什么。",
        soloNothing: "什么都不做",
        soloCapsLock: "开关大写",
        soloEscape: "按下 Escape",
        activeNow: "正在运行",
        panelCaptionFormat: "%1$@会按住 %2$@。",
        manageButton: "设置…",
        soloInputSource: "切换输入法；长按开关大写锁定",
        mappingForeignMapping: "另一个 App 的按键映射使用了所选按键。请在那个 App 里删除映射：仅退出它并不够。",
        mappingSystemRefused: "macOS 拒绝了按键映射。请重新连接键盘或重启 Mac，然后重新打开此功能。",
        keyboardTapRefused: "macOS 显示 Vorssaint 已获得辅助功能权限，但仍拒绝了键盘监听，更新后可能出现这种情况。请在系统设置 › 隐私与安全性 › 辅助功能中用减号按钮移除 Vorssaint，再重新添加，然后退出并重新打开 Vorssaint。",
        keyboardTapNeedsInputMonitoring: "由于未允许输入监控，macOS 不允许 Vorssaint 监听键盘。请在系统设置 › 隐私与安全性 › 输入监控中打开 Vorssaint，然后退出并重新打开 Vorssaint。"
    )

    static let zhTW = SuperKeyStrings(
        pageTitle: "超級鍵",
        hubDescription: "把一個按鍵變成你選擇的修飾鍵組合。",
        enableToggle: "將此鍵用作 Super 鍵",
        enableCaption: "按住它再按任何鍵。請在下方選擇一個或多個修飾鍵。",
        modifierKeysNote: "請在系統設定 › 鍵盤 › 輔助按鍵中將此按鍵保留為預設動作。",
        sourceKey: "要按住的按鍵",
        capsLockKey: "大寫鎖定",
        rightKeyFormat: "右側%@",
        holdHint: "按住",
        soloSection: "單獨輕按",
        soloCaption: "沒有按下其他鍵時，輕按一下會做什麼。",
        soloNothing: "什麼都不做",
        soloCapsLock: "開關大寫",
        soloEscape: "按下 Escape",
        activeNow: "正在運作",
        panelCaptionFormat: "%1$@會按住 %2$@。",
        manageButton: "設定…",
        soloInputSource: "切換輸入法；長按切換大寫鎖定",
        mappingForeignMapping: "另一個 App 的按鍵對應使用了所選按鍵。請在那個 App 裡移除對應：只結束它並不夠。",
        mappingSystemRefused: "macOS 拒絕了按鍵對應。請重新連接鍵盤或重新啟動 Mac，然後重新開啟此功能。",
        keyboardTapRefused: "macOS 顯示 Vorssaint 已獲得輔助使用權限，但仍拒絕了鍵盤監聽，更新後可能出現這種情況。請在系統設定 › 隱私權與安全性 › 輔助使用中用減號按鈕移除 Vorssaint，再重新加入，然後結束並重新打開 Vorssaint。",
        keyboardTapNeedsInputMonitoring: "由於未允許輸入監控，macOS 不允許 Vorssaint 監聽鍵盤。請在系統設定 › 隱私權與安全性 › 輸入監控中開啟 Vorssaint，然後結束並重新打開 Vorssaint。"
    )

    static let zhHK = SuperKeyStrings(
        pageTitle: "超級鍵",
        hubDescription: "將一個按鍵變成你揀嘅修飾鍵組合。",
        enableToggle: "將此鍵用作 Super 鍵",
        enableCaption: "按住佢再撳任何鍵。喺下面揀一個或多個修飾鍵。",
        modifierKeysNote: "請喺系統設定 › 鍵盤 › 輔助按鍵入面將呢個按鍵保留為預設動作。",
        sourceKey: "要按住嘅按鍵",
        capsLockKey: "大寫鎖定",
        rightKeyFormat: "右側%@",
        holdHint: "按住",
        soloSection: "單獨輕撳",
        soloCaption: "無撳其他鍵嘅時候，輕撳一下會做乜。",
        soloNothing: "咩都唔做",
        soloCapsLock: "開關大寫",
        soloEscape: "撳 Escape",
        activeNow: "正在運作",
        panelCaptionFormat: "%1$@會按住 %2$@。",
        manageButton: "設定…",
        soloInputSource: "切換輸入法；長撳切換大寫鎖定",
        mappingForeignMapping: "另一個 App 嘅按鍵對應用咗所選按鍵。請喺嗰個 App 度移除對應：淨係結束佢唔夠。",
        mappingSystemRefused: "macOS 拒絕咗按鍵對應。請重新接駁鍵盤或者重新啟動 Mac，然後重新開啟呢個功能。",
        keyboardTapRefused: "macOS 顯示 Vorssaint 已經有輔助使用權限，但仲係拒絕咗鍵盤監聽，更新之後可能會咁。請喺系統設定 › 隱私權與安全性 › 輔助使用入面用減號掣移除 Vorssaint，再重新加入，然後結束並重新打開 Vorssaint。",
        keyboardTapNeedsInputMonitoring: "因為未允許輸入監察，macOS 唔俾 Vorssaint 監聽鍵盤。請喺系統設定 › 隱私權與安全性 › 輸入監察入面開啟 Vorssaint，然後結束並重新打開 Vorssaint。"
    )
    static let uk = SuperKeyStrings(
        pageTitle: "Супер-клавіша",
        hubDescription: "Перетворює одну клавішу на обране вами поєднання модифікаторів.",
        enableToggle: "Використовувати цю клавішу як супер-клавішу",
        enableCaption: "Утримуйте її та натисніть будь-яку клавішу. Виберіть один або кілька модифікаторів нижче.",
        modifierKeysNote: "Залиште для цієї клавіші типову дію в розділі «Системні параметри › Клавіатура › Клавіші-модифікатори».",
        sourceKey: "Клавіша для утримання",
        capsLockKey: "Caps Lock",
        rightKeyFormat: "Правий %@",
        holdHint: "Утримати",
        soloSection: "Окреме натискання",
        soloCaption: "Що робить коротке натискання, коли не натиснуто інших клавіш.",
        soloNothing: "Нічого",
        soloCapsLock: "Вмикати й вимикати Caps Lock",
        soloEscape: "Натискати Escape",
        activeNow: "Зараз працює",
        panelCaptionFormat: "%1$@ утримує %2$@.",
        manageButton: "Налаштувати…",
        soloInputSource: "Перемикати джерело вводу; утримувати для Caps Lock",
        mappingForeignMapping: "Прив’язка клавіш іншої програми використовує обрану клавішу. Видаліть її у тій програмі: просто закрити її недостатньо.",
        mappingSystemRefused: "macOS відхилила прив’язку клавіш. Перепідключіть клавіатуру або перезавантажте Mac, потім увімкніть знову.",
        keyboardTapRefused: "macOS показує, що Vorssaint дозволено «Доступність», але все одно відхилила перехоплення клавіатури. Таке буває після оновлення. У розділі «Системні параметри › Приватність і безпека › Доступність» видаліть Vorssaint кнопкою «мінус», додайте знову, а потім завершіть і знову відкрийте Vorssaint.",
        keyboardTapNeedsInputMonitoring: "macOS не дозволила Vorssaint стежити за клавіатурою, бо для нього не дозволено «Моніторинг введення». Увімкніть Vorssaint у розділі «Системні параметри › Приватність і безпека › Моніторинг введення», а потім завершіть і знову відкрийте Vorssaint."
    )
}
