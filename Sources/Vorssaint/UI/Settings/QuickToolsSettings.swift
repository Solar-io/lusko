// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

struct QuickToolsSettings: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var features = FeatureRuntime.shared
    @ObservedObject private var permissions = Permissions.shared
    @ObservedObject private var micMute = MicMuteService.shared
    @ObservedObject private var quickToggles = QuickTogglesService.shared
    @ObservedObject private var launcher = QuickLauncherService.shared
    @ObservedObject private var cameraPreview = CameraPreviewService.shared
    @ObservedObject private var scratchpad = ScratchpadService.shared
    @ObservedObject private var brightness = BrightnessService.shared
    @AppStorage(DefaultsKey.quickLauncherShortcutEnabled) private var launcherShortcutEnabled = true
    @AppStorage(DefaultsKey.micMuteShortcutEnabled) private var micShortcutEnabled = false
    @AppStorage(DefaultsKey.quitAppsShortcutEnabled) private var quitAllShortcutEnabled = false
    @AppStorage(DefaultsKey.quitAppsExceptFrontShortcutEnabled) private var quitOthersShortcutEnabled = false
    @AppStorage(DefaultsKey.cameraPreviewShortcutEnabled) private var cameraShortcutEnabled = false
    @AppStorage(DefaultsKey.scratchpadShortcutEnabled) private var scratchpadShortcutEnabled = false
    @AppStorage(DefaultsKey.scratchpadRetention) private var scratchpadRetention = ScratchpadRetention.never.rawValue
    @AppStorage(DefaultsKey.scratchpadCloseOnClickOutside) private var scratchpadCloseOnClickOutside = true
    @AppStorage(DefaultsKey.scratchpadBackgroundOpacity) private var scratchpadBackgroundOpacity = 0.0
    @AppStorage(DefaultsKey.luskoScratchpadColor) private var scratchpadColor = LuskoPadColor.defaultsValue  // LUSKO: pad colour preset
    @AppStorage(DefaultsKey.scratchpadTextSize) private var scratchpadTextSize = ScratchpadSupport.defaultTextSize
    @AppStorage(DefaultsKey.scratchpadFontFamily) private var scratchpadFontFamily = ScratchpadFont.systemFamily
    @AppStorage(DefaultsKey.scratchpadFontWeight) private var scratchpadFontWeight = ScratchpadFont.defaultWeight.rawValue
    @AppStorage(DefaultsKey.luskoScratchpadTextFormat) private var scratchpadTextFormat = ScratchpadTextFormat.defaultsValue  // LUSKO: rich text
    @AppStorage(DefaultsKey.micMuteMenuBarIndicator) private var micMenuBarIndicator = false
    @AppStorage(DefaultsKey.cleaningModeKeepScreenVisible) private var cleaningModeKeepScreenVisible = false

    /// LUSKO: the tool this page was opened for; only that one is drawn (LuskoToolPage).
    var focus: SettingsSectionAnchor?

    private func shows(_ feature: AppFeature) -> Bool {
        feature.isAvailable && LuskoToolPage.shows(feature, focus: focus)
    }

    /// LUSKO: one tool's page already has its name as the page title.
    @ViewBuilder
    private func sectionTitle(_ title: String) -> some View {
        if focus == nil { Text(title) }
    }

    private var openScratchpadButton: some View {
        Button {
            ScratchpadService.shared.show()
        } label: {
            Label(FeatureStrings.scratchpad(l10n.language).openButton, systemImage: "note.text")
        }
    }

    var body: some View {
        Form {
            if shows(.quickLauncher) {
                Section {
                    Button {
                        QuickLauncherService.shared.show()
                    } label: {
                        Label(l10n.s.launcherOpenNow, systemImage: "square.grid.2x2")
                    }
                    Text(l10n.s.launcherCaption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(l10n.s.launcherEditHint)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                    Toggle(l10n.s.quickToolShortcutToggle, isOn: $launcherShortcutEnabled)
                        .onChange(of: launcherShortcutEnabled) { _, _ in
                            QuickLauncherService.shared.syncWithPreferences()
                        }
                    ShortcutPreferenceRow(role: .quickLauncher,
                                          isEnabled: launcherShortcutEnabled) {
                        QuickLauncherService.shared.syncWithPreferences()
                    }
                    if launcherShortcutEnabled, launcher.shortcutRegistrationFailed {
                        Text(l10n.s.shortcutUnavailable)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                } header: {
                    sectionTitle(l10n.s.launcherName)
                }
                .settingsFormSectionAnchor(.quickLauncher)
            }

            if shows(.quickToggles) {
                Section {
                    Button {
                        QuickTogglesService.shared.toggleDarkMode()
                    } label: {
                        Label(colorScheme == .dark
                                ? FeatureStrings.quickToggles(l10n.language).darkModeToLight
                                : FeatureStrings.quickToggles(l10n.language).darkModeToDark,
                              systemImage: colorScheme == .dark ? "sun.max.fill" : "moon.fill")
                    }
                    if brightness.keyboardLightEnabled != nil {
                        Toggle(isOn: Binding(
                            get: { brightness.keyboardLightEnabled ?? false },
                            set: { brightness.setKeyboardLightEnabled($0) }
                        )) {
                            Label(FeatureStrings.brightness(l10n.language).keyboardLight,
                                  systemImage: "keyboard")
                        }
                        HStack(spacing: 8) {
                            Slider(value: Binding(
                                get: { Double(brightness.keyboardLightLevel ?? 0) },
                                set: { brightness.setKeyboardLightLevel(Float($0)) }
                            ), in: 0...1, onEditingChanged: brightness.keyboardLightDragChanged)
                            .accessibilityLabel(
                                FeatureStrings.brightness(l10n.language).keyboardLight)
                            Text("\(Int(((brightness.keyboardLightLevel ?? 0) * 100).rounded()))%")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 34, alignment: .trailing)
                        }
                    }
                    DiskExclusionsList()
                    Text(FeatureStrings.quickToggles(l10n.language).panelCaption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } header: {
                    sectionTitle(FeatureStrings.quickToggles(l10n.language).pageTitle)
                }
                .settingsFormSectionAnchor(.quickToggles)
                .onAppear { brightness.refreshKeyboardLight() }
            }

            if shows(.quitApps) {
                Section {
                    Button {
                        QuickTogglesService.shared.showQuitApps()
                    } label: {
                        Label(FeatureStrings.quickToggles(l10n.language).quitAllTitle,
                              systemImage: "xmark.app")
                    }
                    QuitAllExceptionsList()
                    Toggle("\(l10n.s.quickToolShortcutToggle): \(FeatureStrings.quickToggles(l10n.language).quitAllTitle)",
                           isOn: $quitAllShortcutEnabled)
                        .onChange(of: quitAllShortcutEnabled) { _, _ in
                            QuickTogglesService.shared.syncWithPreferences()
                        }
                    ShortcutPreferenceRow(role: .quitAll,
                                          isEnabled: quitAllShortcutEnabled) {
                        QuickTogglesService.shared.syncWithPreferences()
                    }
                    if quitAllShortcutEnabled, quickToggles.shortcutRegistrationFailed {
                        Text(l10n.s.shortcutUnavailable)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    Toggle("\(l10n.s.quickToolShortcutToggle): \(FeatureStrings.quickToggles(l10n.language).quitOthersTitle)",
                           isOn: $quitOthersShortcutEnabled)
                        .onChange(of: quitOthersShortcutEnabled) { _, _ in
                            QuickTogglesService.shared.syncWithPreferences()
                        }
                    ShortcutPreferenceRow(role: .quitAllExceptFront,
                                          isEnabled: quitOthersShortcutEnabled) {
                        QuickTogglesService.shared.syncWithPreferences()
                    }
                    if quitOthersShortcutEnabled, quickToggles.othersShortcutRegistrationFailed {
                        Text(l10n.s.shortcutUnavailable)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    Text(l10n.s.quitAppsCaption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } header: {
                    sectionTitle(l10n.s.quitAppsName)
                }
                .settingsFormSectionAnchor(.quitApps)
            }

            if shows(.micMute) {
                Section {
                    Button {
                        MicMuteService.shared.toggle()
                    } label: {
                        Label(micMute.isMuted ? l10n.s.micUnmuteName : l10n.s.micMuteName,
                              systemImage: micMute.isMuted ? "mic.slash.fill" : "mic")
                    }
                    if micMute.isMuted {
                        Label(l10n.s.micMutedHUD, systemImage: "mic.slash.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    Text(l10n.s.micMuteCaption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Toggle(l10n.s.micMuteMenuBarToggle, isOn: $micMenuBarIndicator)
                    Text(l10n.s.micMuteMenuBarCaption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Toggle(l10n.s.quickToolShortcutToggle, isOn: $micShortcutEnabled)
                        .onChange(of: micShortcutEnabled) { _, _ in
                            MicMuteService.shared.syncWithPreferences()
                        }
                    ShortcutPreferenceRow(role: .micMute,
                                          isEnabled: micShortcutEnabled) {
                        MicMuteService.shared.syncWithPreferences()
                    }
                    if micShortcutEnabled, micMute.shortcutRegistrationFailed {
                        Text(l10n.s.shortcutUnavailable)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                } header: {
                    sectionTitle(l10n.s.micMuteName)
                }
                .settingsFormSectionAnchor(.micMute)
            }

            if shows(.cameraPreview) {
                Section {
                    Button {
                        CameraPreviewService.shared.show()
                    } label: {
                        Label(FeatureStrings.cameraPreview(l10n.language).openButton,
                              systemImage: "web.camera")
                    }
                    Text(FeatureStrings.cameraPreview(l10n.language).panelCaption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Toggle(l10n.s.quickToolShortcutToggle, isOn: $cameraShortcutEnabled)
                        .onChange(of: cameraShortcutEnabled) { _, _ in
                            CameraPreviewService.shared.syncWithPreferences()
                        }
                    ShortcutPreferenceRow(role: .cameraPreview,
                                          isEnabled: cameraShortcutEnabled) {
                        CameraPreviewService.shared.syncWithPreferences()
                    }
                    if cameraShortcutEnabled, cameraPreview.shortcutRegistrationFailed {
                        Text(l10n.s.shortcutUnavailable)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    if permissions.camera == .denied {
                        CameraPermissionRow()
                    }
                } header: {
                    sectionTitle(FeatureStrings.cameraPreview(l10n.language).pageTitle)
                }
                .settingsFormSectionAnchor(.cameraPreview)
            }

            if shows(.wallpaper) {
                Section {
                    WallpaperSection(collapsible: false)  // LUSKO: pick a picture here, not only in the menu
                    Toggle(FeatureStrings.wallpaper(l10n.language).applyAllDisplays,
                           isOn: Binding(
                            get: { WallpaperService.shared.applyAllDisplays },
                            set: { WallpaperService.shared.applyAllDisplays = $0 }
                           ))
                    Button {
                        WallpaperService.shared.openSystemWallpaperSettings()
                    } label: {
                        Label(FeatureStrings.wallpaper(l10n.language).openSystemSettings,
                              systemImage: "gearshape")
                    }
                } header: {
                    sectionTitle(FeatureStrings.wallpaper(l10n.language).pageTitle)
                }
                .settingsFormSectionAnchor(.wallpaper)
            }

            if shows(.scratchpad) {
                Section {
                    // LUSKO: the page header already has Open and this description.
                    if focus == nil {
                        openScratchpadButton
                        Text(FeatureStrings.scratchpad(l10n.language).panelCaption)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    LuskoPadPlaceRows()  // LUSKO: island, window or docked at a side of the screen
                    Picker(FeatureStrings.scratchpad(l10n.language).retentionTitle,
                           selection: $scratchpadRetention) {
                        Text(FeatureStrings.scratchpad(l10n.language).retentionNever)
                            .tag(ScratchpadRetention.never.rawValue)
                        Text(FeatureStrings.scratchpad(l10n.language).retentionDay)
                            .tag(ScratchpadRetention.day.rawValue)
                        Text(FeatureStrings.scratchpad(l10n.language).retentionWeek)
                            .tag(ScratchpadRetention.week.rawValue)
                        Text(FeatureStrings.scratchpad(l10n.language).retentionMonth)
                            .tag(ScratchpadRetention.month.rawValue)
                    }
                    Text(FeatureStrings.scratchpad(l10n.language).retentionCaption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Toggle(FeatureStrings.scratchpad(l10n.language).closeOnClickOutside,
                           isOn: $scratchpadCloseOnClickOutside)
                        .onChange(of: scratchpadCloseOnClickOutside) { _, _ in
                            ScratchpadService.shared.outsideClickPreferenceDidChange()
                        }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(FeatureStrings.scratchpad(l10n.language).textSize)
                            Spacer()
                            Text("\(Int(ScratchpadSupport.sanitizedTextSize(scratchpadTextSize)))")
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Slider(value: scratchpadTextSizeBinding,
                               in: ScratchpadSupport.textSizeRange,
                               step: 1)
                    }
                    scratchpadFontRows
                    // LUSKO: rich text is the default; Markdown keeps today's editor.
                    Picker(FeatureStrings.scratchpad(l10n.language).textFormatTitle,
                           selection: $scratchpadTextFormat) {
                        Text(FeatureStrings.scratchpad(l10n.language).textFormatRich)
                            .tag(ScratchpadTextFormat.rich.rawValue)
                        Text(FeatureStrings.scratchpad(l10n.language).textFormatMarkdown)
                            .tag(ScratchpadTextFormat.markdown.rawValue)
                    }
                    .onChange(of: scratchpadTextFormat) { _, _ in
                        ScratchpadService.shared.textFormatDidChange()
                    }
                    Text(FeatureStrings.scratchpad(l10n.language).textFormatCaption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    LuskoPadColorSettingsRow(selection: $scratchpadColor)  // LUSKO: pad colour presets
                    VStack(alignment: .leading, spacing: 6) {
                        Text(FeatureStrings.scratchpad(l10n.language).backgroundOpacity)
                        Slider(value: scratchpadBackgroundOpacityBinding,
                               in: ScratchpadSupport.backgroundOpacityRange,
                               step: 0.05)
                            .disabled(LuskoPadColor.sanitized(scratchpadColor) != .standard)  // LUSKO: a chosen colour is always solid
                        HStack {
                            Text(FeatureStrings.scratchpad(l10n.language).backgroundTranslucent)
                            Spacer()
                            Text(FeatureStrings.scratchpad(l10n.language).backgroundOpaque)
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    Toggle(l10n.s.quickToolShortcutToggle, isOn: $scratchpadShortcutEnabled)
                        .onChange(of: scratchpadShortcutEnabled) { _, _ in
                            ScratchpadService.shared.syncWithPreferences()
                        }
                    ShortcutPreferenceRow(role: .scratchpad,
                                          isEnabled: scratchpadShortcutEnabled) {
                        ScratchpadService.shared.syncWithPreferences()
                    }
                    if scratchpadShortcutEnabled, scratchpad.shortcutRegistrationFailed {
                        Text(l10n.s.shortcutUnavailable)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                } header: {
                    sectionTitle(FeatureStrings.scratchpad(l10n.language).pageTitle)
                }
                .settingsFormSectionAnchor(.scratchpad)
            }

            if shows(.cleaningMode) {
                Section {
                    Button {
                        CleaningModeManager.shared.activate()
                    } label: {
                        Label(l10n.s.cleaningStartNow, systemImage: "bubbles.and.sparkles")
                    }
                    Text(l10n.s.cleaningPanelCaption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Toggle(l10n.s.cleaningKeepScreenVisibleToggle, isOn: $cleaningModeKeepScreenVisible)
                    Text(l10n.s.cleaningKeepScreenVisibleCaption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } header: {
                    sectionTitle(l10n.s.cleaningMenuItem)
                }
                .settingsFormSectionAnchor(.cleaningMode)
            }
        }
        .formStyle(.mixer)  // LUSKO: sections on Lusko cards, not the system grey box (Lusko/Bridge/LuskoTheme.swift)
    }

    private var scratchpadBackgroundOpacityBinding: Binding<Double> {
        Binding(
            get: { ScratchpadSupport.sanitizedBackgroundOpacity(scratchpadBackgroundOpacity) },
            set: { scratchpadBackgroundOpacity = ScratchpadSupport.sanitizedBackgroundOpacity($0) }
        )
    }

    private static let installedFontFamilies = ScratchpadFont.installedFamilies()

    /// Family and weight for every text-editing area, with a line drawn in
    /// the choice so it can be judged before it is used.
    private var scratchpadFontRows: some View {
        let strings = FeatureStrings.scratchpad(l10n.language)
        let choice = ScratchpadFont(storedFamily: scratchpadFontFamily, storedWeight: scratchpadFontWeight)
        // A family that has since been uninstalled stays selectable, so the
        // picker keeps showing what is stored instead of a blank.
        var families = Self.installedFontFamilies
        if !choice.isSystem, !families.contains(choice.family) { families.insert(choice.family, at: 0) }
        return VStack(alignment: .leading, spacing: 6) {
            Picker(strings.fontTitle, selection: $scratchpadFontFamily) {
                Text(strings.fontSystem).tag(ScratchpadFont.systemFamily)
                Divider()
                ForEach(families, id: \.self) { Text($0).tag($0) }
            }
            Picker(strings.fontWeightTitle, selection: $scratchpadFontWeight) {
                ForEach(Array(ScratchpadFontWeight.allCases.enumerated()), id: \.element) { index, weight in
                    Text(strings.fontWeightNames[index]).tag(weight.rawValue)
                }
            }
            Text("The quick brown fox jumps over the lazy dog 0123456789")
                .font(choice.swiftUIFont(size: CGFloat(ScratchpadSupport.sanitizedTextSize(scratchpadTextSize))))
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityHidden(true)
        }
    }

    private var scratchpadTextSizeBinding: Binding<Double> {
        Binding(
            get: { ScratchpadSupport.sanitizedTextSize(scratchpadTextSize) },
            set: { scratchpadTextSize = ScratchpadSupport.sanitizedTextSize($0) }
        )
    }
}

/// The camera state has no re-prompt once denied, so the row goes straight
/// to System Settings instead of offering a dead request button.
private struct CameraPermissionRow: View {
    @ObservedObject private var l10n = L10n.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.circle.fill")
                    .foregroundStyle(.orange)
                Text(FeatureStrings.cameraPreview(l10n.language).permName)
                Spacer()
                Text(l10n.s.permissionMissing)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            Button(l10n.s.permissionOpenSettings) {
                Permissions.shared.openCameraSettings()
            }
            .controlSize(.small)
        }
    }
}
