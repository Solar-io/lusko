// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-3 (docs/lusko/WPW-WRITER.md §8). The Strike window's Behavior page: the default mode, what happens at Return, the triggers,
// spelling, and every Strike hotkey in one table. It draws and writes the defaults store; the rules live in `LuskoWriterSettings`,
// `LuskoWriterMode` and, for the hotkeys, `LuskoWriterHotkeyConflicts`.

import SwiftUI

struct LuskoWriterBehaviorPage: View {
    @AppStorage(LuskoWriterDefaults.defaultModeKey) private var defaultMode = LuskoWriterAppRules.globalDefault.rawValue
    @AppStorage(LuskoWriterDefaults.askKey) private var ask = LuskoWriterReturnPolicy.AskMode.whenWordsChange.rawValue
    @AppStorage(LuskoWriterDefaults.t2EnabledKey) private var t2Enabled = true
    @AppStorage(LuskoWriterDefaults.t3PauseKey) private var t3Pause = LuskoWriterDefaults.defaultT3Pause
    @AppStorage(LuskoWriterDefaults.writeWhileTypingKey) private var writeWhileTyping = true
    @AppStorage(LuskoWriterDefaults.dialectKey) private var dialect = LuskoWriterDialect.systemDefault(
        localeIdentifier: Locale.current.identifier).rawValue
    @AppStorage(LuskoWriterDefaults.commasKey) private var commas = false

    private var modeHelp: String { (LuskoWriterMode.parse(defaultMode) ?? LuskoWriterAppRules.globalDefault).help }

    var body: some View {
        LuskoWriterPageColumn {
            LuskoWriterSection(title: LuskoWriterStrings.defaultModeHeader) {
                LuskoWriterGroup {
                    LuskoWriterRow(title: LuskoWriterStrings.defaultModeLabel, detail: modeHelp) {
                        Picker(LuskoWriterStrings.defaultModeLabel, selection: $defaultMode) {
                            ForEach(LuskoWriterMode.globalChoices, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
                        }
                        .labelsHidden()
                        .frame(width: 138)
                    }
                }
            }
            LuskoWriterSection(title: LuskoWriterStrings.askHeader) {
                LuskoWriterGroup {
                    LuskoWriterRow(title: LuskoWriterStrings.askLabel, detail: LuskoWriterStrings.askDetail) {
                        Picker(LuskoWriterStrings.askLabel, selection: $ask) {
                            Text(LuskoWriterStrings.askAlways).tag(LuskoWriterReturnPolicy.AskMode.always.rawValue)
                            Text(LuskoWriterStrings.askWhenWordsChange).tag(LuskoWriterReturnPolicy.AskMode.whenWordsChange.rawValue)
                            Text(LuskoWriterStrings.askNever).tag(LuskoWriterReturnPolicy.AskMode.never.rawValue)
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                }
            }
            LuskoWriterSection(title: LuskoWriterStrings.triggersHeader) {
                LuskoWriterGroup {
                    LuskoWriterRow(title: LuskoWriterStrings.triggerT2, detail: LuskoWriterStrings.triggerT2Detail) {
                        LuskoWriterSwitch(title: LuskoWriterStrings.triggerT2, isOn: $t2Enabled)
                    }
                    LuskoWriterRowDivider()
                    VStack(alignment: .leading, spacing: 4) {
                        LuskoWriterSliderRow(title: LuskoWriterStrings.triggerT3Label,
                                             value: Binding(get: { t3Pause },
                                                            set: { t3Pause = min(max($0, LuskoWriterDefaults.t3PauseRange.lowerBound),
                                                                                 LuskoWriterDefaults.t3PauseRange.upperBound) }),
                                             range: LuskoWriterDefaults.t3PauseRange, step: 0.1,
                                             text: LuskoWriterStrings.triggerT3Value)
                        LuskoWriterCaption(LuskoWriterStrings.triggerT3Detail)
                            .padding(.horizontal, 12).padding(.bottom, 8)
                    }
                    LuskoWriterRowDivider()
                    LuskoWriterRow(title: LuskoWriterStrings.writeWhileTypingToggle, detail: LuskoWriterStrings.writeWhileTypingDetail) {
                        LuskoWriterSwitch(title: LuskoWriterStrings.writeWhileTypingToggle, isOn: $writeWhileTyping)
                    }
                }
            }
            LuskoWriterSection(title: LuskoWriterStrings.dialectHeader) {
                LuskoWriterGroup {
                    LuskoWriterRow(title: LuskoWriterStrings.dialectLabel) {
                        Picker(LuskoWriterStrings.dialectLabel, selection: $dialect) {
                            Text(LuskoWriterStrings.dialectUS).tag(LuskoWriterDialect.enUS.rawValue)
                            Text(LuskoWriterStrings.dialectGB).tag(LuskoWriterDialect.enGB.rawValue)
                        }
                        .labelsHidden()
                        .frame(width: 138)
                    }
                    LuskoWriterRowDivider()
                    LuskoWriterRow(title: LuskoWriterStrings.commasToggle, detail: LuskoWriterStrings.commasDetail) {
                        LuskoWriterSwitch(title: LuskoWriterStrings.commasToggle, isOn: $commas)
                    }
                }
            }
            LuskoWriterSection(title: LuskoWriterStrings.shortcutsHeader) {
                LuskoWriterShortcutsTable()
            }
        }
    }
}
