// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Strings for the floating permission guide: the little card that walks the
/// person through System Settings and notices the grant by itself. Same
/// contract as the other FeatureStrings structs: memberwise init in
/// declaration order, one static per language, all in this file.
struct PermissionGuideStrings {
    let title: String
    let stepOpen: String
    let stepToggle: String
    let stepReturn: String
    let waiting: String
    let granted: String
    let closeHelp: String
    /// Shown once the wait has gone on a while: the usual cause is an entry
    /// left by an earlier copy of the app, which macOS shows as on but no
    /// longer honours.
    let staleHint: String
    let startOver: String
    let relaunch: String
    /// Before System Settings is open: the macOS prompt is still the person's to answer.
    var awaitingAnswer = "Waiting for your answer to the macOS prompt."
    var openSettings = "Open System Settings"
    var notNow = "Not now"
    /// macOS 27.3 moved Accessibility to "System & App Protection Override", a list the app is not in
    /// until the person adds it. Page, button and sheet names are Apple's own, per language.
    let overrideAdd: String
    let overridePick: String
    let overrideButton: String
    let overrideWarning: String
    let overrideConfirm: String
    let overrideSignIn: String
    /// "Choose Apps" lists the app as "No apps" and + stops offering the override; only removing the entry
    /// starts again. The card cannot see that list, so the way out is always on it.
    let overrideRecover: String
    /// From macOS 27.3 Full Disk Access is a row to find, an app to add with +, a sheet whose blue button
    /// grants only folders, Apple's warning and a password. The warning line above is shared.
    let fdaList: String
    let fdaAdd: String
    let fdaBypass: String
    let fdaConfirm: String
    let fdaSignIn: String
    let fdaRecover: String
}

extension FeatureStrings {
    static func permissionGuide(_ language: AppLanguage) -> PermissionGuideStrings { LuskoBranding.feature(unbrandedPermissionGuide(language), language) }; static func unbrandedPermissionGuide(_ language: AppLanguage) -> PermissionGuideStrings { // LUSKO: rename, docs/lusko/BRANDING.md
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

extension PermissionGuideStrings {
    static let ko = PermissionGuideStrings(
        title: "접근 허용",
        stepOpen: "macOS가 시스템 설정의 올바른 목록을 열었습니다.",
        stepToggle: "그 목록에서 Vorssaint를 켜세요.",
        stepReturn: "여기로 돌아오세요. 이 카드가 자동으로 확인합니다.",
        waiting: "권한을 기다리는 중…",
        granted: "권한이 허용되었습니다!",
        closeHelp: "닫기",
        staleHint: "목록에서 이미 켜져 있나요? 그 항목은 이전 앱 사본의 것입니다. 다시 시작하여 교체하세요.",
        startOver: "다시 시작",
        relaunch: "적용하려면 다시 실행",
        awaitingAnswer: "macOS 확인 창의 응답을 기다리는 중입니다.",
        openSettings: "시스템 설정 열기",
        notNow: "나중에",
        overrideAdd: "‘시스템 및 앱 보호 기능 오버라이드’ 페이지에서 +를 누르세요.",
        overridePick: "Vorssaint를 선택하세요.",
        overrideButton: "‘앱 선택’이 아니라 ‘시스템 보호 기능 오버라이드’를 누르세요.",
        overrideWarning: "다음에 Apple의 빨간색 경고 화면이 나타납니다. 정상이며, 이 권한으로 할 수 있는 모든 일이 표시됩니다.",
        overrideConfirm: "아래로 스크롤해 다섯 항목 모두에서 OK를 누른 다음 ‘시스템 및 앱 보호 기능 오버라이드’ 허용 버튼을 누르세요.",
        overrideSignIn: "Mac 암호를 입력하세요. 이 카드가 자동으로 확인합니다.",
        overrideRecover: "실수로 ‘앱 선택’을 눌렀나요? 목록에서 Vorssaint를 선택하고 −를 누른 다음 암호를 입력하고 1단계부터 다시 시작하세요.",
        fdaList: "목록에서 ‘전체 디스크 접근 권한’을 클릭하세요. 보이지 않으면 아래로 스크롤하세요.",
        fdaAdd: "+를 클릭하고 Vorssaint를 선택해 추가하세요. 이미 있다면 켜세요.",
        fdaBypass: "파란색 ‘폴더 선택’이 아니라 ‘시스템 보호 기능 우회’를 클릭하세요.",
        fdaConfirm: "아래로 스크롤하며 각 항목의 OK를 누른 다음 ‘전체 디스크 접근 켜기’를 클릭하세요.",
        fdaSignIn: "Mac 암호를 입력하세요. macOS가 Vorssaint를 종료하고 다시 열겠냐고 하면 수락하세요.",
        fdaRecover: "실수로 ‘폴더 선택’을 눌렀나요? 창을 닫고 전체 디스크 접근 권한을 다시 열어 +로 Vorssaint를 추가하세요."
    )
    static let uk = PermissionGuideStrings(
        title: "Надання доступу",
        stepOpen: "macOS відкрила Системні параметри на потрібному списку.",
        stepToggle: "Увімкніть Vorssaint у тому списку.",
        stepReturn: "Поверніться. Ця картка помітить сама.",
        waiting: "Очікування дозволу…",
        granted: "Дозвіл надано!",
        closeHelp: "Закрити",
        staleHint: "Вже є в тому списку? Той запис належить попередній копії програми. Почніть заново, щоб замінити її.",
        startOver: "Почати заново",
        relaunch: "Перезапустити для застосування",
        awaitingAnswer: "Очікування вашої відповіді на запит macOS.",
        openSettings: "Відкрити Системні параметри",
        notNow: "Не зараз",
        overrideAdd: "На сторінці «Обхід захисту системи та програм» натисніть +.",
        overridePick: "Виберіть Vorssaint.",
        overrideButton: "Натисніть «Обхід системних захистів», а не «Оберіть програми».",
        overrideWarning: "Далі з’явиться червоне попередження Apple. Так і має бути: у ньому перелічено все, що дає цей дозвіл.",
        overrideConfirm: "Прокрутіть униз, натисніть OK в усіх п’яти пунктах, а потім «Дозволити обхід захисту системи та програм».",
        overrideSignIn: "Введіть пароль Mac. Ця картка помітить сама.",
        overrideRecover: "Випадково натиснули «Оберіть програми»? Виділіть Vorssaint у списку, натисніть −, введіть пароль і почніть знову з кроку 1.",
        fdaList: "Натисніть «Повний доступ до диска» у списку. Якщо його не видно, прокрутіть униз.",
        fdaAdd: "Натисніть +, виберіть Vorssaint і додайте. Уже в списку? Увімкніть його.",
        fdaBypass: "Натисніть «Обхід системних захистів», а не синю кнопку «Обрати папки».",
        fdaConfirm: "Натисніть OK біля кожного пункту, прокручуючи вниз, а тоді «Увімкнути повний доступ до диска».",
        fdaSignIn: "Введіть пароль Mac. Якщо macOS запропонує закрити й знову відкрити Vorssaint, погодьтеся.",
        fdaRecover: "Випадково натиснули «Обрати папки»? Закрийте вікно, знову відкрийте «Повний доступ до диска» й додайте Vorssaint кнопкою +."
    )
}

extension PermissionGuideStrings {
    static let enUS = PermissionGuideStrings(
        title: "Allow access",
        stepOpen: "macOS opened System Settings on the right list.",
        stepToggle: "Turn Vorssaint on in that list.",
        stepReturn: "Come back. This card notices by itself.",
        waiting: "Waiting for the permission…",
        granted: "Permission granted!",
        closeHelp: "Close",
        staleHint: "Already on in that list? That entry belongs to an earlier copy of the app. Start over to replace it.",
        startOver: "Start over",
        relaunch: "Relaunch to apply",
        overrideAdd: "On the page “System & App Protection Override”, press +.",
        overridePick: "Pick Vorssaint.",
        overrideButton: "Press “Override System Protections”, not “Choose Apps”.",
        overrideWarning: "Apple’s red warning screen comes next. That is expected: it lists everything this permission allows.",
        overrideConfirm: "Scroll down, press OK on all five items, then “Allow System & App Protection Override”.",
        overrideSignIn: "Enter your Mac password. This card notices by itself.",
        overrideRecover: "Pressed “Choose Apps” by mistake? Select Vorssaint in the list, press −, enter your password, then start again at step 1.",
        fdaList: "Click “Full Disk Access” in the list. Scroll down if you don’t see it.",
        fdaAdd: "Click +, choose Vorssaint and add it. Already listed? Switch it on.",
        fdaBypass: "Click “Bypass System Protections”, not the blue “Choose Folders”.",
        fdaConfirm: "Click OK on each item, scrolling down, then “Turn On Full Disk Access”.",
        fdaSignIn: "Enter your Mac password. If macOS offers to quit and reopen Vorssaint, accept.",
        fdaRecover: "Pressed “Choose Folders” by mistake? Click Done, open Full Disk Access again and add Vorssaint with +."
    )

    static let ptBR = PermissionGuideStrings(
        title: "Permitir acesso",
        stepOpen: "O macOS abriu os Ajustes do Sistema na lista certa.",
        stepToggle: "Ligue o Vorssaint nessa lista.",
        stepReturn: "Volte para cá. Este cartão percebe sozinho.",
        waiting: "Esperando a permissão…",
        granted: "Permissão concedida!",
        closeHelp: "Fechar",
        staleHint: "Já está ativado nessa lista? Essa entrada pertence a uma cópia anterior do app. Recomece para substituí-la.",
        startOver: "Recomeçar",
        relaunch: "Reabrir para aplicar",
        awaitingAnswer: "Esperando sua resposta ao aviso do macOS.",
        openSettings: "Abrir Ajustes do Sistema",
        notNow: "Agora não",
        overrideAdd: "Na página “Ignorar Proteção do Sistema e dos Apps”, clique em +.",
        overridePick: "Escolha o Vorssaint.",
        overrideButton: "Clique em “Ignorar Proteções do Sistema”, não em “Escolher Apps”.",
        overrideWarning: "Depois vem a tela vermelha de aviso da Apple. É esperado: ela lista tudo o que essa permissão libera.",
        overrideConfirm: "Role para baixo, clique em OK nos cinco itens e depois em “Permitir Anulação da Proteção do Sistema e dos Apps”.",
        overrideSignIn: "Digite a senha do Mac. Este cartão percebe sozinho.",
        overrideRecover: "Pressionou “Escolher Apps” por engano? Selecione o Vorssaint na lista, pressione −, digite sua senha e recomece pelo passo 1.",
        fdaList: "Clique em “Acesso Total ao Disco” na lista. Role para baixo se não aparecer.",
        fdaAdd: "Clique em +, escolha o Vorssaint e adicione. Já está na lista? Ative-o.",
        fdaBypass: "Clique em “Ignorar Proteções do Sistema”, não no botão azul “Escolher Pastas”.",
        fdaConfirm: "Clique em OK em cada item, rolando para baixo, e depois em “Ativar Acesso Total ao Disco”.",
        fdaSignIn: "Digite a senha do Mac. Se o macOS oferecer encerrar e reabrir o Vorssaint, aceite.",
        fdaRecover: "Pressionou “Escolher Pastas” por engano? Feche essa janela, abra Acesso Total ao Disco de novo e adicione o Vorssaint com +."
    )

    static let ru = PermissionGuideStrings(
        title: "Разрешение доступа",
        stepOpen: "macOS открыл Системные настройки на нужном списке.",
        stepToggle: "Включите Vorssaint в этом списке.",
        stepReturn: "Вернитесь сюда. Карточка заметит сама.",
        waiting: "Ожидание разрешения…",
        granted: "Разрешение получено!",
        closeHelp: "Закрыть",
        staleHint: "Уже включено в этом списке? Эта запись относится к прежней копии приложения. Начните заново, чтобы заменить её.",
        startOver: "Начать заново",
        relaunch: "Перезапустить для применения",
        awaitingAnswer: "Ожидание вашего ответа на запрос macOS.",
        openSettings: "Открыть Системные настройки",
        notNow: "Не сейчас",
        overrideAdd: "На странице «Обход защиты системы и приложений» нажмите +.",
        overridePick: "Выберите Vorssaint.",
        overrideButton: "Нажмите «Обойти защиту системы», а не «Выбор приложений».",
        overrideWarning: "Затем появится красное предупреждение Apple. Так и должно быть: в нём перечислено всё, что даёт это разрешение.",
        overrideConfirm: "Прокрутите вниз, нажмите OK у всех пяти пунктов, затем «Разрешить обход защиты системы и приложений».",
        overrideSignIn: "Введите пароль Mac. Карточка заметит сама.",
        overrideRecover: "Случайно нажали «Выбор приложений»? Выделите Vorssaint в списке, нажмите −, введите пароль и начните снова с шага 1.",
        fdaList: "Нажмите «Полный доступ к диску» в списке. Если его не видно, прокрутите вниз.",
        fdaAdd: "Нажмите +, выберите Vorssaint и добавьте. Уже в списке? Включите его.",
        fdaBypass: "Нажмите «Обойти системные механизмы защиты», а не синюю кнопку «Выбрать папки».",
        fdaConfirm: "Нажмите OK у каждого пункта, прокручивая вниз, затем «Включить полный доступ к диску».",
        fdaSignIn: "Введите пароль Mac. Если macOS предложит закрыть и снова открыть Vorssaint, согласитесь.",
        fdaRecover: "Случайно нажали «Выбрать папки»? Закройте окно, снова откройте «Полный доступ к диску» и добавьте Vorssaint кнопкой +."
    )

    static let es = PermissionGuideStrings(
        title: "Permitir el acceso",
        stepOpen: "macOS abrió los Ajustes del Sistema en la lista correcta.",
        stepToggle: "Activa Vorssaint en esa lista.",
        stepReturn: "Vuelve aquí. Esta tarjeta lo nota sola.",
        waiting: "Esperando el permiso…",
        granted: "¡Permiso concedido!",
        closeHelp: "Cerrar",
        staleHint: "¿Ya está activado en esa lista? Esa entrada pertenece a una copia anterior de la app. Empieza de nuevo para reemplazarla.",
        startOver: "Empezar de nuevo",
        relaunch: "Reabrir para aplicar",
        awaitingAnswer: "Esperando tu respuesta al aviso de macOS.",
        openSettings: "Abrir Ajustes del Sistema",
        notNow: "Ahora no",
        overrideAdd: "En la página «Anulación de las protecciones del sistema y las apps», pulsa +.",
        overridePick: "Elige Vorssaint.",
        overrideButton: "Pulsa «Anular protecciones del sistema», no «Seleccionar apps».",
        overrideWarning: "Después aparece la pantalla roja de advertencia de Apple. Es normal: enumera todo lo que permite este permiso.",
        overrideConfirm: "Desplázate hacia abajo, pulsa OK en los cinco apartados y luego «Permitir anular las protecciones del sistema y las apps».",
        overrideSignIn: "Escribe la contraseña del Mac. Esta tarjeta lo nota sola.",
        overrideRecover: "¿Pulsaste «Seleccionar apps» por error? Selecciona Vorssaint en la lista, pulsa −, escribe tu contraseña y vuelve al paso 1.",
        fdaList: "Haz clic en «Acceso total al disco» en la lista. Desplázate hacia abajo si no lo ves.",
        fdaAdd: "Pulsa +, elige Vorssaint y añádelo. ¿Ya aparece? Actívalo.",
        fdaBypass: "Pulsa «Eludir protecciones del sistema», no el botón azul «Seleccionar carpetas».",
        fdaConfirm: "Pulsa OK en cada elemento, desplazándote hacia abajo, y después «Activar acceso total al disco».",
        fdaSignIn: "Escribe la contraseña del Mac. Si macOS ofrece salir y volver a abrir Vorssaint, acepta.",
        fdaRecover: "¿Pulsaste «Seleccionar carpetas» por error? Cierra esa ventana, vuelve a abrir Acceso total al disco y añade Vorssaint con +."
    )

    static let de = PermissionGuideStrings(
        title: "Zugriff erlauben",
        stepOpen: "macOS hat die Systemeinstellungen mit der richtigen Liste geöffnet.",
        stepToggle: "Schalte Vorssaint in dieser Liste ein.",
        stepReturn: "Komm zurück. Diese Karte merkt es von selbst.",
        waiting: "Warten auf die Berechtigung…",
        granted: "Berechtigung erteilt!",
        closeHelp: "Schließen",
        staleHint: "In der Liste schon eingeschaltet? Dieser Eintrag gehört zu einer früheren Kopie der App. Neu beginnen, um ihn zu ersetzen.",
        startOver: "Neu beginnen",
        relaunch: "Zum Übernehmen neu starten",
        awaitingAnswer: "Warten auf deine Antwort auf die macOS-Abfrage.",
        openSettings: "Systemeinstellungen öffnen",
        notNow: "Nicht jetzt",
        overrideAdd: "Klicke auf der Seite „Umgehen von Schutzfunktionen für System und Apps“ auf +.",
        overridePick: "Wähle Vorssaint.",
        overrideButton: "Klicke auf „Schutzfunktionen des Systems umgehen“, nicht auf „Apps“.",
        overrideWarning: "Danach folgt Apples roter Warnbildschirm. Das ist normal: Er listet alles auf, was diese Berechtigung erlaubt.",
        overrideConfirm: "Scrolle nach unten, klicke bei allen fünf Punkten auf OK, dann auf „Umgehen der Schutzfunktionen für System und Apps erlauben“.",
        overrideSignIn: "Gib dein Mac-Passwort ein. Diese Karte merkt es von selbst.",
        overrideRecover: "Versehentlich „Apps“ gedrückt? Wähle Vorssaint in der Liste aus, drücke −, gib dein Passwort ein und beginne wieder bei Schritt 1.",
        fdaList: "Klicke in der Liste auf „Festplattenvollzugriff“. Scrolle nach unten, falls du ihn nicht siehst.",
        fdaAdd: "Klicke auf +, wähle Vorssaint und füge es hinzu. Schon in der Liste? Dann aktiviere es.",
        fdaBypass: "Klicke auf „Schutzfunktionen des Systems umgehen“, nicht auf das blaue „Ordner auswählen“.",
        fdaConfirm: "Klicke bei jedem Eintrag auf OK, scrolle dabei nach unten, und dann auf „Festplattenvollzugriff aktivieren“.",
        fdaSignIn: "Gib dein Mac-Passwort ein. Wenn macOS anbietet, Vorssaint zu beenden und neu zu öffnen, stimme zu.",
        fdaRecover: "Versehentlich „Ordner auswählen“ gedrückt? Schließe das Fenster, öffne Festplattenvollzugriff erneut und füge Vorssaint mit + hinzu."
    )

    static let fr = PermissionGuideStrings(
        title: "Autoriser l’accès",
        stepOpen: "macOS a ouvert les Réglages Système sur la bonne liste.",
        stepToggle: "Activez Vorssaint dans cette liste.",
        stepReturn: "Revenez ici. Cette carte le remarque toute seule.",
        waiting: "En attente de l’autorisation…",
        granted: "Autorisation accordée\u{00A0}!",
        closeHelp: "Fermer",
        staleHint: "Déjà activé dans cette liste\u{00A0}? Cette entrée appartient à une copie précédente de l’app. Recommencez pour la remplacer.",
        startOver: "Recommencer",
        relaunch: "Relancer pour appliquer",
        awaitingAnswer: "En attente de votre réponse à la demande de macOS.",
        openSettings: "Ouvrir Réglages Système",
        notNow: "Pas maintenant",
        overrideAdd: "Sur la page «\u{00A0}Ignorer les protections du système et des apps\u{00A0}», cliquez sur +.",
        overridePick: "Choisissez Vorssaint.",
        overrideButton: "Cliquez sur «\u{00A0}Ignorer les protections système\u{00A0}», pas sur «\u{00A0}Choisir des apps\u{00A0}».",
        overrideWarning: "Vient ensuite l’écran d’avertissement rouge d’Apple. C’est normal\u{00A0}: il énumère tout ce que cette autorisation permet.",
        overrideConfirm: "Faites défiler, cliquez sur OK pour les cinq éléments, puis sur «\u{00A0}Permettre d’ignorer les protections du système et des apps\u{00A0}».",
        overrideSignIn: "Saisissez le mot de passe du Mac. Cette carte le remarque toute seule.",
        overrideRecover: "Vous avez cliqué sur «\u{00A0}Choisir des apps\u{00A0}» par erreur\u{00A0}? Sélectionnez Vorssaint dans la liste, cliquez sur −, saisissez votre mot de passe, puis reprenez à l’étape 1.",
        fdaList: "Cliquez sur «\u{00A0}Accès complet au disque\u{00A0}» dans la liste. Faites défiler si vous ne le voyez pas.",
        fdaAdd: "Cliquez sur +, choisissez Vorssaint et ajoutez-le. Déjà dans la liste\u{00A0}? Activez-le.",
        fdaBypass: "Cliquez sur «\u{00A0}Contourner les protections système\u{00A0}», pas sur le bouton bleu «\u{00A0}Choisir des dossiers\u{00A0}».",
        fdaConfirm: "Cliquez sur OK pour chaque élément en faisant défiler, puis sur «\u{00A0}Activer l’accès complet au disque\u{00A0}».",
        fdaSignIn: "Saisissez le mot de passe du Mac. Si macOS propose de quitter et rouvrir Vorssaint, acceptez.",
        fdaRecover: "Vous avez cliqué sur «\u{00A0}Choisir des dossiers\u{00A0}» par erreur\u{00A0}? Fermez la fenêtre, rouvrez Accès complet au disque et ajoutez Vorssaint avec +."
    )

    static let it = PermissionGuideStrings(
        title: "Consenti l’accesso",
        stepOpen: "macOS ha aperto le Impostazioni di Sistema sull’elenco giusto.",
        stepToggle: "Attiva Vorssaint in quell’elenco.",
        stepReturn: "Torna qui. Questa scheda se ne accorge da sola.",
        waiting: "In attesa del permesso…",
        granted: "Permesso concesso!",
        closeHelp: "Chiudi",
        staleHint: "Già attivo in quell’elenco? Quella voce appartiene a una copia precedente dell’app. Ricomincia per sostituirla.",
        startOver: "Ricomincia",
        relaunch: "Riavvia per applicare",
        awaitingAnswer: "In attesa della tua risposta alla richiesta di macOS.",
        openSettings: "Apri Impostazioni di Sistema",
        notNow: "Non ora",
        overrideAdd: "Nella pagina “Ignora protezioni di sistema e app”, fai clic su +.",
        overridePick: "Scegli Vorssaint.",
        overrideButton: "Fai clic su “Ignora protezioni di sistema”, non su “Scegli app”.",
        overrideWarning: "Poi compare la schermata di avviso rossa di Apple. È normale: elenca tutto ciò che questo permesso consente.",
        overrideConfirm: "Scorri in basso, fai clic su OK per tutte e cinque le voci, poi su “Consenti di ignorare le protezioni di sistema e app”.",
        overrideSignIn: "Inserisci la password del Mac. Questa scheda se ne accorge da sola.",
        overrideRecover: "Hai premuto “Scegli app” per errore? Seleziona Vorssaint nell’elenco, premi −, inserisci la password e ricomincia dal passaggio 1.",
        fdaList: "Fai clic su “Accesso completo al disco” nell’elenco. Scorri in basso se non lo vedi.",
        fdaAdd: "Fai clic su +, scegli Vorssaint e aggiungilo. È già nell’elenco? Attivalo.",
        fdaBypass: "Fai clic su “Ignora le protezioni di sistema”, non sul pulsante blu “Scegli cartelle”.",
        fdaConfirm: "Fai clic su OK per ogni voce, scorrendo in basso, poi su “Attiva l’accesso completo al disco”.",
        fdaSignIn: "Inserisci la password del Mac. Se macOS propone di uscire e riaprire Vorssaint, accetta.",
        fdaRecover: "Hai premuto “Scegli cartelle” per errore? Chiudi la finestra, riapri Accesso completo al disco e aggiungi Vorssaint con +."
    )

    static let ja = PermissionGuideStrings(
        title: "アクセスを許可",
        stepOpen: "macOSがシステム設定の該当リストを開きました。",
        stepToggle: "そのリストでVorssaintをオンにしてください。",
        stepReturn: "ここに戻ってください。このカードが自動で気づきます。",
        waiting: "許可を待っています…",
        granted: "許可されました！",
        closeHelp: "閉じる",
        staleHint: "リストではすでにオンになっていますか？その項目は以前のコピーのものです。やり直して置き換えてください。",
        startOver: "やり直す",
        relaunch: "再起動して適用",
        awaitingAnswer: "macOSの確認ダイアログへの応答を待っています。",
        openSettings: "システム設定を開く",
        notNow: "今はしない",
        overrideAdd: "「システムとアプリの保護の上書き」ページで+をクリックします。",
        overridePick: "Vorssaintを選びます。",
        overrideButton: "「アプリを選択」ではなく「システム保護を上書き」をクリックします。",
        overrideWarning: "次にAppleの赤い警告画面が表示されます。これは想定どおりで、この権限でできることがすべて示されます。",
        overrideConfirm: "下にスクロールして5項目すべてでOKを押し、「システムとアプリの保護の上書きを許可」をクリックします。",
        overrideSignIn: "Macのパスワードを入力します。このカードが自動で気づきます。",
        overrideRecover: "誤って「アプリを選択」を押しましたか？ 一覧でVorssaintを選び、−を押してパスワードを入力し、手順1からやり直してください。",
        fdaList: "一覧の「フルディスクアクセス」をクリックします。見当たらない場合は下へスクロールしてください。",
        fdaAdd: "+をクリックし、Vorssaintを選んで追加します。すでにある場合はオンにします。",
        fdaBypass: "青い「フォルダを選択」ではなく「システム保護を無視」をクリックします。",
        fdaConfirm: "下へスクロールしながら各項目でOKを押し、「フルディスクアクセスをオンにする」をクリックします。",
        fdaSignIn: "Macのパスワードを入力します。macOSがVorssaintの終了と再起動を提案したら、承諾してください。",
        fdaRecover: "誤って「フォルダを選択」を押しましたか？ そのウインドウを閉じ、「フルディスクアクセス」をもう一度開いて+でVorssaintを追加してください。"
    )

    static let zhHans = PermissionGuideStrings(
        title: "允许访问",
        stepOpen: "macOS 已打开系统设置的对应列表。",
        stepToggle: "在列表中开启 Vorssaint。",
        stepReturn: "回到这里，本卡片会自动察觉。",
        waiting: "正在等待权限…",
        granted: "权限已授予！",
        closeHelp: "关闭",
        staleHint: "列表里已经打开了？那条记录属于此 App 的早期副本。重新开始以替换它。",
        startOver: "重新开始",
        relaunch: "重新启动以生效",
        awaitingAnswer: "正在等待你回应 macOS 的提示。",
        openSettings: "打开系统设置",
        notNow: "以后",
        overrideAdd: "在“系统与App保护覆盖”页面上，点按 +。",
        overridePick: "选取 Vorssaint。",
        overrideButton: "点按“覆盖系统保护”，而不是“选取App”。",
        overrideWarning: "接下来会出现 Apple 的红色警告画面。这是正常的：它会列出此权限允许的所有操作。",
        overrideConfirm: "向下滚动，在全部五项上点按 OK，然后点按“允许系统与App保护覆盖”。",
        overrideSignIn: "输入 Mac 密码。本卡片会自动察觉。",
        overrideRecover: "误按了“选取 App”？请在列表中选中 Vorssaint，按 −，输入密码，然后从第 1 步重新开始。",
        fdaList: "在列表中点按“完全磁盘访问权限”。如果看不到，请向下滚动。",
        fdaAdd: "点按 +，选取 Vorssaint 并添加。已在列表中？请打开它。",
        fdaBypass: "点按“绕过系统保护”，不要点蓝色的“选取文件夹”。",
        fdaConfirm: "向下滚动，在每一项上点按 OK，然后点按“打开完全磁盘访问”。",
        fdaSignIn: "输入 Mac 密码。如果 macOS 提议退出并重新打开 Vorssaint，请接受。",
        fdaRecover: "误按了“选取文件夹”？关闭该窗口，重新打开“完全磁盘访问权限”，再用 + 添加 Vorssaint。"
    )

    static let zhTW = PermissionGuideStrings(
        title: "允許取用",
        stepOpen: "macOS 已開啟系統設定的對應清單。",
        stepToggle: "在清單中開啟 Vorssaint。",
        stepReturn: "回到這裡，本卡片會自動察覺。",
        waiting: "正在等待權限…",
        granted: "已授予權限！",
        closeHelp: "關閉",
        staleHint: "清單裡已經開啟了？那筆項目屬於此 App 的早期副本。重新開始以取代它。",
        startOver: "重新開始",
        relaunch: "重新啟動以套用",
        awaitingAnswer: "正在等待你回應 macOS 的提示。",
        openSettings: "打開系統設定",
        notNow: "稍後再說",
        overrideAdd: "在「覆蓋系統與App防護」頁面上，按一下 +。",
        overridePick: "選擇 Vorssaint。",
        overrideButton: "按一下「覆蓋系統防護」，而不是「選擇App」。",
        overrideWarning: "接著會出現 Apple 的紅色警告畫面。這是正常的：它會列出此權限允許的所有操作。",
        overrideConfirm: "向下捲動，在全部五個項目上按 OK，然後按「允許覆蓋系統與App防護」。",
        overrideSignIn: "輸入 Mac 密碼。本卡片會自動察覺。",
        overrideRecover: "不小心按了「選擇 App」？請在列表中選取 Vorssaint，按下 −，輸入密碼，然後從步驟 1 重新開始。",
        fdaList: "在列表中按一下「完全取用磁碟」。如果沒看到，請向下捲動。",
        fdaAdd: "按一下 +，選擇 Vorssaint 並加入。已在列表中？請將它開啟。",
        fdaBypass: "按一下「繞過系統防護」，而不是藍色的「選擇檔案夾」。",
        fdaConfirm: "向下捲動，在每個項目上按 OK，然後按「開啟『完全取用磁碟』」。",
        fdaSignIn: "輸入 Mac 密碼。如果 macOS 提議結束並重新打開 Vorssaint，請接受。",
        fdaRecover: "不小心按了「選擇檔案夾」？關閉該視窗，重新打開「完全取用磁碟」，再用 + 加入 Vorssaint。"
    )

    static let zhHK = PermissionGuideStrings(
        title: "允許取用",
        stepOpen: "macOS 已開啟系統設定的對應清單。",
        stepToggle: "在清單中開啟 Vorssaint。",
        stepReturn: "回到這裡，本卡片會自動察覺。",
        waiting: "正在等待權限…",
        granted: "已授予權限！",
        closeHelp: "關閉",
        staleHint: "清單裡已經開啟了？那筆項目屬於此 App 的早期副本。重新開始以取代它。",
        startOver: "重新開始",
        relaunch: "重新啟動以套用",
        awaitingAnswer: "正在等待你回應 macOS 的提示。",
        openSettings: "打開系統設定",
        notNow: "暫時不要",
        overrideAdd: "在「系統與App保護覆蓋」頁面上，按一下 +。",
        overridePick: "選擇 Vorssaint。",
        overrideButton: "按一下「覆蓋系統保護」，而不是「選擇App」。",
        overrideWarning: "接著會出現 Apple 的紅色警告畫面。這是正常的：它會列出此權限允許的所有操作。",
        overrideConfirm: "向下捲動，在全部五個項目上按 OK，然後按「允許系統與App保護覆蓋」。",
        overrideSignIn: "輸入 Mac 密碼。本卡片會自動察覺。",
        overrideRecover: "不小心按了「選擇 App」？請在列表中選取 Vorssaint，按下 −，輸入密碼，然後由步驟 1 重新開始。",
        fdaList: "在列表中按一下「完整磁碟取用」。如果看不到，請向下捲動。",
        fdaAdd: "按一下 +，選擇 Vorssaint 並加入。已在列表中？請將它開啟。",
        fdaBypass: "按一下「繞過系統保護」，而不是藍色的「選擇資料夾」。",
        fdaConfirm: "向下捲動，在每個項目上按 OK，然後按「開啟完整磁碟取用」。",
        fdaSignIn: "輸入 Mac 密碼。如果 macOS 提議結束並重新打開 Vorssaint，請接受。",
        fdaRecover: "不小心按了「選擇資料夾」？關閉該視窗，重新打開「完整磁碟取用」，再用 + 加入 Vorssaint。"
    )
}
