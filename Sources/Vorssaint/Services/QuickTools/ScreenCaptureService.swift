// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import Carbon.HIToolbox
import Combine

/// Shared state for the chooser. Every overlay panel observes the same value,
/// so changing a mode on one display updates the controls on all displays.
final class ScreenCaptureSelectionOptions: ObservableObject {
    /// LUSKO: grows by one when Add in the mode palette installs a mode.
    @Published private(set) var availableTools: [ScreenCaptureTool]
    let showsCaptureMenu: Bool
    let controlsInNotch: Bool
    /// LUSKO: a chooser opened over a running recording offers only its own
    /// tool, so it lists no dimmed modes and Add never widens it.
    let scopedToRecording: Bool
    var hasFocusedControl = false
    var onPresentationReady: (() -> Void)?
    var onSelectionProgressChange: ((Bool) -> Void)?
    var onCaptureControlsSurfaceChange: ((CGRect, CGFloat) -> Void)?
    let recorderAudio = RecorderSelectionAudioOptions()
    @Published private(set) var selectedTool: ScreenCaptureTool
    @Published var offersRepeatLastRegion = false
    var onSelectionChange: (() -> Void)?
    /// The overlay asked for a timed capture (LUSKO: capture timer).
    var onTimerRequested: ((Int) -> Void)?
    /// LUSKO: Add on a dimmed mode in the palette.
    var onAddRequested: ((ScreenCaptureTool) -> Void)?
    /// LUSKO: the dimmed mode whose number key was just pressed; its Add
    /// lights up briefly instead of the mode being selected.
    @Published private(set) var addHighlight: ScreenCaptureTool?
    private var addHighlightReset: DispatchWorkItem?

    init(availableTools: [ScreenCaptureTool], selectedTool: ScreenCaptureTool,
         showsCaptureMenu: Bool, controlsInNotch: Bool = false, scopedToRecording: Bool = false) {
        precondition(availableTools.contains(selectedTool))
        self.scopedToRecording = scopedToRecording
        self.availableTools = availableTools
        self.selectedTool = selectedTool
        self.showsCaptureMenu = showsCaptureMenu
        self.controlsInNotch = controlsInNotch
    }

    func select(_ tool: ScreenCaptureTool) {
        guard availableTools.contains(tool), selectedTool != tool else { return }
        selectedTool = tool
        onSelectionChange?()
    }

    // MARK: Modes that are not installed (LUSKO)

    /// Every mode in key order, the ones not installed dimmed with Add.
    var paletteEntries: [LuskoCaptureModes.Entry] {
        LuskoCaptureModes.paletteEntries(offered: availableTools, listsNotInstalled: !scopedToRecording)
    }

    /// Whether the palette on screen shows `tool` dimmed, with Add.
    func listsNotInstalled(_ tool: ScreenCaptureTool) -> Bool {
        showsCaptureMenu && !scopedToRecording
            && LuskoCaptureModes.isListedNotInstalled(tool, offered: availableTools)
    }

    /// Adds the newly installed modes. The selected mode stays on offer, so
    /// `availableTools.contains(selectedTool)` still holds.
    func offer(_ tools: [ScreenCaptureTool]) {
        guard tools.contains(selectedTool), tools != availableTools else { return }
        availableTools = tools
    }

    func requestAdd(_ tool: ScreenCaptureTool) {
        guard listsNotInstalled(tool) else { return }
        onAddRequested?(tool)
    }

    /// The number key of a dimmed mode selects nothing. It is still taken,
    /// and points at that mode's Add for a moment.
    func pointToAdd(_ tool: ScreenCaptureTool) -> Bool {
        guard listsNotInstalled(tool) else { return false }
        addHighlight = tool
        addHighlightReset?.cancel()
        let reset = DispatchWorkItem { [weak self] in self?.addHighlight = nil }
        addHighlightReset = reset
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9, execute: reset)
        return true
    }
}

/// One entry point for screenshot, recording, screen text and color. It owns
/// each tool's own capture shortcut and one shared selection surface; the
/// established feature services still own what happens after selection.
final class ScreenCaptureService: ObservableObject {
    static let shared = ScreenCaptureService()

    /// The tools whose own shortcut could not be registered, so each tool's
    /// settings can say so.
    @Published private(set) var toolShortcutRegistrationFailures: Set<ScreenCaptureTool> = []

    /// One hotkey per tool, built from the tool list so a new mode cannot be
    /// added without one. Ids continue past the hand-assigned quick tool
    /// range, which ends at 24.
    private let toolHotkeys: [ScreenCaptureTool: QuickToolHotkey] = {
        var next: UInt32 = 25
        var hotkeys: [ScreenCaptureTool: QuickToolHotkey] = [:]
        for tool in ScreenCaptureTool.allCases {
            hotkeys[tool] = QuickToolHotkey(id: next)
            next += 1
        }
        return hotkeys
    }()
    private var selection: ScreenshotSelectionController?
    private var options: ScreenCaptureSelectionOptions?
    private var countdown: DispatchWorkItem?
    private var countdownTools: [ScreenCaptureTool]?
    /// LUSKO: capture timer. One state machine drives both the timed capture
    /// asked for in the overlay and the Settings delay.
    private var timer = LuskoCaptureTimer()
    private var timerFreezes = false
    private var forceFreezeNextSession = false
    /// LUSKO: the mode Add is installing, so the chooser grows instead of closing.
    private var addingTool: ScreenCaptureTool?
    private var escapeMonitors: [Any] = []

    var protectedWindowIDs: Set<CGWindowID> {
        selection?.protectedWindowIDs ?? []
    }

    private init() {
        for (tool, hotkey) in toolHotkeys {
            hotkey.onPress = { [weak self] in self?.capture(initial: tool, fromShortcut: true) }
        }
    }

    func syncWithPreferences() {
        let availableTools = ScreenCaptureTool.available()
        guard !availableTools.isEmpty else {
            toolShortcutRegistrationFailures = []
            toolHotkeys.values.forEach { $0.unregister() }
            cancelSelection()
            return
        }
        followAvailability(availableTools)
        syncToolShortcuts(availableTools: availableTools, defaults: UserDefaults.standard)
    }

    /// An open chooser or countdown closes when the modes change under it.
    /// LUSKO: the one exception is the mode Add just installed, which joins
    /// the open chooser instead.
    private func followAvailability(_ availableTools: [ScreenCaptureTool]) {
        guard let activeTools = options?.availableTools ?? countdownTools,
              ScreenshotSupport.captureAvailabilityChanged(activeTools: activeTools,
                                                           availableTools: availableTools)
        else { return }
        if let options, !options.scopedToRecording, let adding = addingTool,
           let grown = LuskoCaptureModes.toolsAfterAdding(adding, active: activeTools,
                                                          available: availableTools) {
            options.offer(grown)
        } else {
            cancelSelection()
        }
    }

    /// A tool's own shortcut opens the same chooser already on that mode. A
    /// tool whose feature is not installed leaves its combination free for
    /// whatever else wants it.
    private func syncToolShortcuts(availableTools: [ScreenCaptureTool],
                                   defaults: UserDefaults) {
        var failures: Set<ScreenCaptureTool> = []
        for (tool, hotkey) in toolHotkeys {
            let keys = tool.dedicatedShortcut
            let enabled = availableTools.contains(tool) && defaults.bool(forKey: keys.enabledKey)
            if !hotkey.sync(enabled: enabled, shortcut: keys.role.savedShortcut,
                            storageKey: keys.role.storageKey) {
                failures.insert(tool)
            }
        }
        toolShortcutRegistrationFailures = failures
    }

    func suspend() {
        toolHotkeys.values.forEach { $0.unregister() }
        cancelSelection()
    }

    /// Opens the same chooser from every feature surface. A feature-specific
    /// button merely picks the initial mode; the person can switch before
    /// selecting anything.
    func capture(initial preferred: ScreenCaptureTool? = nil, fromShortcut: Bool = false,
                 showsMenu: Bool? = nil) {
        let recorder = ScreenRecorderService.shared
        if preferred == .recording, AppFeature.screenRecorder.isAvailable,
           recorder.stopOrCancelActiveCapture() {
            return
        }
        let duringRecording = recorder.hasActiveCapture
        if duringRecording {
            guard let preferred, preferred.opensDuringRecording(fromShortcut: fromShortcut) else { return }
        }
        if timer.isCounting {
            cancelSelection()
            return
        }
        guard selection == nil, !ScreenshotSelectionController.isSessionOnScreen else { return }

        let available = ScreenCaptureTool.available()
        guard !available.isEmpty else { return }
        let selected = preferred.flatMap { available.contains($0) ? $0 : nil }
            ?? (available.contains(.screenshot) ? .screenshot : available[0])
        if duringRecording, selected != preferred { return }
        // The digit keys switch tools even with the menu hidden, so a
        // selection that runs over a recording offers only its own tool.
        let tools = duringRecording ? [selected] : available

        guard Permissions.shared.screenRecording else {
            // Color sampling itself needs no capture permission, so its
            // direct action keeps the native path when capture access is off.
            if selected == .color {
                ColorSamplerService.shared.pickNative()
            } else {
                Permissions.shared.requestScreenRecording()
            }
            return
        }
        if selected == .recording,
           !ScreenRecorderService.shared.prepareForSelection() {
            return
        }

        let showsCaptureMenu = showsMenu ?? selected.showsCaptureMenu(fromShortcut: fromShortcut)
        let delay = selected == .screenshot
            ? ScreenshotSupport.sanitizedDelay(
                UserDefaults.standard.integer(forKey: DefaultsKey.screenshotDelay))
            : 0
        guard delay > 0 else {
            beginSelection(tools: tools, selected: selected, showsCaptureMenu: showsCaptureMenu)
            return
        }
        startCountdown(seconds: delay, tools: tools, selected: selected,
                       showsCaptureMenu: showsCaptureMenu, freezes: false)
    }

    /// LUSKO: capture timer. The overlay asked to wait `seconds` and then grab
    /// the screen as it is, so a menu opened in between is still open in the
    /// picture. The overlay leaves first (it never took focus from the app in
    /// front), and the grab at zero is frozen whatever the freeze preference
    /// says, because a live capture would let the menu close on the first click.
    private func startTimedCapture(seconds: Int) {
        guard let options, !timer.isCounting,
              LuskoCaptureTimer.allowedDelays.contains(seconds),
              options.selectedTool == .screenshot || options.selectedTool == .text
        else { return }
        let tools = options.availableTools
        let selected = options.selectedTool
        let showsMenu = options.showsCaptureMenu
        LuskoCaptureTimer.remember(seconds)
        cancelSelection()
        startCountdown(seconds: seconds, tools: tools, selected: selected,
                       showsCaptureMenu: showsMenu, freezes: true)
    }

    /// LUSKO: Add on a dimmed mode. It installs through the Additional
    /// applications page's own path and the chooser switches to the new mode.
    /// A mode that could not work yet (a permission it needs is missing, or
    /// this Mac cannot run it) closes the chooser and opens that page on it.
    private func addCaptureMode(_ tool: ScreenCaptureTool) {
        guard let options, options.listsNotInstalled(tool) else { return }
        let installer = LuskoCaptureModesLive.Installer()
        let route = LuskoCaptureModes.addRoute(for: tool,
                                               isHardwareSupported: tool.feature.isHardwareSupported,
                                               isGranted: LuskoCaptureModesLive.isGranted)
        if route == .openAdditionalApplications { cancelSelection() }
        addingTool = tool
        LuskoCaptureModes.add(tool, route: route, to: installer)
        addingTool = nil
        guard route == .installHere, self.options === options else { return }
        if options.availableTools.contains(tool) {
            options.select(tool)
        } else if !tool.feature.isAvailable {
            cancelSelection()
            installer.showInAdditionalApplications(featureID: tool.feature.rawValue)
        }
    }

    private func startCountdown(seconds: Int, tools: [ScreenCaptureTool],
                                selected: ScreenCaptureTool, showsCaptureMenu: Bool,
                                freezes: Bool) {
        guard timer.start(seconds: seconds) else { return }
        countdownTools = tools
        timerFreezes = freezes
        installEscapeMonitors()
        QuickToolHUD.showCountdown(seconds)
        scheduleTick(tools: tools, selected: selected, showsCaptureMenu: showsCaptureMenu)
    }

    private func scheduleTick(tools: [ScreenCaptureTool], selected: ScreenCaptureTool,
                              showsCaptureMenu: Bool) {
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            switch self.timer.tick() {
            case .display(let remaining):
                QuickToolHUD.showCountdown(remaining)
                self.scheduleTick(tools: tools, selected: selected, showsCaptureMenu: showsCaptureMenu)
            case .fire:
                self.countdown = nil
                self.countdownTools = nil
                self.removeEscapeMonitors()
                self.forceFreezeNextSession = self.timerFreezes
                self.beginSelection(tools: tools, selected: selected, showsCaptureMenu: showsCaptureMenu)
                self.forceFreezeNextSession = false
            case .ignored:
                break
            }
        }
        countdown = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    /// Esc cancels a countdown. The countdown never takes focus, so the key
    /// goes to whatever app is in front; the global monitor still sees it.
    private func installEscapeMonitors() {
        removeEscapeMonitors()
        let cancel: (NSEvent) -> Void = { [weak self] event in
            guard event.keyCode == UInt16(kVK_Escape) else { return }
            self?.cancelSelection()
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: cancel) {
            escapeMonitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { event in
            cancel(event)
            return event
        }) {
            escapeMonitors.append(local)
        }
    }

    private func removeEscapeMonitors() {
        escapeMonitors.forEach { NSEvent.removeMonitor($0) }
        escapeMonitors.removeAll()
    }

    private func beginSelection(tools: [ScreenCaptureTool], selected: ScreenCaptureTool,
                               showsCaptureMenu: Bool) {
        guard selection == nil, !ScreenshotSelectionController.isSessionOnScreen else { return }
        let options = ScreenCaptureSelectionOptions(availableTools: tools,
                                                    selectedTool: selected,
                                                    showsCaptureMenu: showsCaptureMenu,
                                                    controlsInNotch: NotchSupport.routesCaptureControls() && NotchService.shared.acceptsSystemFeedback,
                                                    scopedToRecording: ScreenRecorderService.shared.hasActiveCapture)
        options.onTimerRequested = { [weak self] seconds in
            // Later, so the overlay is not torn down inside its own click.
            DispatchQueue.main.async { self?.startTimedCapture(seconds: seconds) }
        }
        options.onAddRequested = { [weak self] tool in
            DispatchQueue.main.async { self?.addCaptureMode(tool) }
        }
        self.options = options
        startSelection(options: options)
    }

    private func startSelection(options: ScreenCaptureSelectionOptions) {
        guard selection == nil, !ScreenshotSelectionController.isSessionOnScreen,
              self.options === options else { return }
        let defaults = UserDefaults.standard
        let policy = ScreenshotSupport.unifiedCapturePolicy(
            for: options.selectedTool,
            screenshotFreeze: defaults.bool(forKey: DefaultsKey.screenshotFreeze),
            screenshotIncludePointer: defaults.bool(forKey: DefaultsKey.screenshotIncludePointer),
            screenshotHideVorssaintWindows: defaults.bool(
                forKey: DefaultsKey.screenshotHideVorssaintWindows))
        let controller = ScreenshotSelectionController(
            freeze: policy.freeze || (forceFreezeNextSession && !policy.usesGeometry),
            includePointer: policy.includePointer,
            showLastRegion: defaults.bool(forKey: DefaultsKey.screenshotShowLastRegion),
            hideVorssaintWindows: policy.hideVorssaintWindows,
            protectedWindowIDs: { [weak options] in
                var windows: Set<CGWindowID> = []
                if AppFeature.screenshot.isAvailable {
                    // The tool can still change while the selection is up, so it
                    // is read here rather than captured. A session on its way out
                    // leaves no tool, and keeps both kinds out.
                    let tool = options?.selectedTool
                    windows = ScreenshotService.shared.protectedWindowIDsForCapture(
                        honoursVisibilityPreference: tool != nil && tool != .recording)
                }
                // The island follows its own preference even without the
                // screenshot feature, and the capture controls it turns into
                // never belong in the pixels.
                if NotchSupport.isEnabled() { windows.formUnion(NotchService.shared.protectedWindowIDs) }
                // LUSKO: capture timer. The countdown's window is still fading at zero.
                return LuskoCaptureTimer.excludedWindows(protected: windows,
                                                         countdownWindow: QuickToolHUD.currentWindowNumber)
            },
            purpose: FeatureStrings.screenshot(L10n.shared.language).screenCaptureTitle,
            mode: policy.usesGeometry ? .geometry : .image,
            supportsScrollingCapture: options.availableTools.contains(.screenshot),
            screenCaptureOptions: options)
        controller.announceRefusal = { QuickToolHUD.show(icon: "lock", message: $0) }  // LUSKO: never learn
        if options.controlsInNotch {
            connectCaptureControlsSurface(options, controller: controller)
            options.onPresentationReady = { [weak self, weak options] in
                guard let self, let options, self.options === options else { return }
                NotchService.shared.presentCaptureControls(options) { [weak self] in self?.cancelSelection() }
            }
        }
        selection = controller
        controller.begin { [weak self, weak controller, weak options] outcome in
            guard let self, let controller, let options,
                  self.selection === controller else { return }
            NotchService.shared.endCaptureControls()
            options.onPresentationReady = nil
            options.onCaptureControlsSurfaceChange = nil
            self.selection = nil
            self.options = nil
            self.route(outcome, selected: options.selectedTool,
                       recorderAudio: options.recorderAudio)
        }
    }

    private func connectCaptureControlsSurface(_ options: ScreenCaptureSelectionOptions,
                                               controller: ScreenshotSelectionController) {
        options.onCaptureControlsSurfaceChange = { [weak self, weak options, weak controller] screenFrame, surfaceHeight in
            guard let self, let options, let controller,
                  self.options === options, self.selection === controller else { return }
            controller.placeFullScreenControlBelowNotch(
                screenFrame: screenFrame,
                surfaceHeight: surfaceHeight)
        }
    }

    private func route(_ outcome: ScreenshotSelectionController.Outcome,
                       selected: ScreenCaptureTool,
                       recorderAudio: RecorderSelectionAudioOptions) {
        guard ScreenshotSupport.captureRouteIsAuthorized(selected: selected) else { return }
        switch outcome {
        case .captured(let capture):
            switch selected {
            case .screenshot:
                ScreenshotService.shared.receiveUnifiedCapture(capture)
            case .text:
                ScreenTextService.shared.receiveUnifiedCapture(capture)
            case .recording, .color:
                showFailure(for: selected)
            }
        case .region(let region):
            guard selected == .recording else {
                showFailure(for: selected)
                return
            }
            ScreenRecorderService.shared.record(region,
                                                audioOptions: recorderAudio)
        case .scrollingRegion(let region):
            guard selected == .screenshot else {
                showFailure(for: selected)
                return
            }
            ScreenshotService.shared.receiveUnifiedScrollingRegion(region)
        case .color(let color):
            guard selected == .color else {
                showFailure(for: selected)
                return
            }
            ColorSamplerService.shared.receiveUnifiedColor(color)
        case .cancelled:
            break
        case .failed:
            showFailure(for: selected)
        }
        if selected == .color { ColorSamplerService.shared.pickEnded() }
    }

    private func showFailure(for tool: ScreenCaptureTool) {
        if tool == .recording {
            let strings = FeatureStrings.recorder(L10n.shared.language)
            QuickToolHUD.show(icon: "record.circle", message: strings.recordFailed)
        } else {
            let strings = FeatureStrings.screenshot(L10n.shared.language)
            QuickToolHUD.show(icon: "camera.viewfinder", message: strings.captureFailed)
        }
    }

    private func cancelSelection() {
        NotchService.shared.endCaptureControls()
        options?.onPresentationReady = nil
        options?.onCaptureControlsSurfaceChange = nil
        countdown?.cancel()
        countdown = nil
        countdownTools = nil
        timer.cancel()
        timer = LuskoCaptureTimer()
        removeEscapeMonitors()
        selection?.cancel()
        selection = nil
        options = nil
    }
}
