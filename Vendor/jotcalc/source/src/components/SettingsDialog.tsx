// Modified by Lusko on 2026-12-22: the data and exchange-rate rows (see the NOTICE file).
import { useId, useLayoutEffect, useMemo, useRef, useState } from 'react'
import type { ReactNode } from 'react'
import { flushSync } from 'react-dom'
import { APP_VERSION, CURRENT_RELEASE, RELEASES } from '../lib/appRelease'
import { formatShortcut } from '../lib/commands'
import type { CommandActions } from '../lib/commands'
import { sheetVariables } from '../lib/editPipeline'
import { normalizeInput } from '../lib/normalizeInput'
import { rowValue } from '../lib/rowValue'
import { reportAvailable } from '../report/settings'
import { ratesLine, sheetCountLabel } from '../lib/settingsText'
import { formatReleaseDate } from '../lib/whatsNew'
import { evaluateDocument } from '../modules/engine/evaluate'
import { isApplePlatform, LIVE_COMMANDS, shortcutLabel } from '../state/commandContext'
import {
  EDITOR_FONT_STACKS,
  EDITOR_SIZE_MAX,
  EDITOR_SIZE_MIN,
  useEditorPrefsStore,
} from '../state/editorPrefsStore'
import type { EditorFont } from '../state/editorPrefsStore'
import { useRatesStore } from '../state/ratesStore'
import { useSheetsStore } from '../state/sheetsStore'
import { useThemeStore } from '../state/themeStore'
import type { ThemeMode } from '../state/themeStore'
import { DARK_THEMES, isDarkThemeId, isLightThemeId, LIGHT_THEMES } from '../lib/themes'
import type { ThemeId, ThemeInfo } from '../lib/themes'
import { useUiStore } from '../state/uiStore'
import { useNow } from '../hooks/useNow'
import { Dialog } from './Dialog'
import { useLiveRatesOn } from '../lib/luskoLiveRates'
import { RatesAttribution } from './RatesAttribution'
import { ReleaseNotes } from './ReleaseNotes'
import { SyntaxTokens } from './SyntaxTokens'
import { AutoThemeIcon, CheckIcon, ChevronLeftIcon, CloseIcon, MoonIcon, SunIcon } from './icons'

type SettingsDialogProps = {
  open: boolean
  /** The same actions the palette and the header call */
  actions: CommandActions
  onClose: () => void
}

const THEME_MODES: { id: ThemeMode; label: string; icon: ReactNode }[] = [
  { id: 'light', label: 'Light', icon: <SunIcon /> },
  { id: 'dark', label: 'Dark', icon: <MoonIcon /> },
  { id: 'auto', label: 'Auto', icon: <AutoThemeIcon /> },
]

const TYPEFACES: { id: EditorFont; label: string }[] = [
  { id: 'serif', label: 'Serif' },
  { id: 'sans', label: 'Sans' },
  { id: 'mono', label: 'Mono' },
  { id: 'system', label: 'System' },
]

/**
 * The preview (Settings artboard) is evaluated, not written down: the values
 * are what the ledger would show. `nights = 6` is evaluated but not shown, so
 * `nights` reads as a variable.
 */
const PREVIEW_TYPED = ['nights = 6', '€138*nights', '48 in to cm']
const PREVIEW_SHOWN_FROM = 1

type PreviewRow = { line: string; number: string; unit: string | null }

function previewRows(locale: string | undefined): { rows: PreviewRow[]; variables: ReadonlySet<string> } {
  const lines = PREVIEW_TYPED.map((line) => normalizeInput(line))
  const results = evaluateDocument(lines, locale).lines
  const rows = lines.slice(PREVIEW_SHOWN_FROM).map((line, index) => {
    const value = rowValue(results[index + PREVIEW_SHOWN_FROM], { locale })
    return value.kind === 'value'
      ? { line, number: value.number, unit: value.unit }
      : { line, number: '', unit: null }
  })
  return { rows, variables: new Set(sheetVariables(lines)) }
}

/** The two lines every theme card shows, in that theme's own colours. */
const SWATCH_LINES = ['rent × 12', '6 ft to m']
const SWATCH_VARIABLES: ReadonlySet<string> = new Set(['rent'])

/**
 * A theme card's picture: a sliver of sidebar with the open sheet's row, and
 * two ledger lines, the second one current (its tint, the accent bar, the
 * caret). It carries the
 * palette's own data-theme / data-palette, so the stylesheet paints it in
 * that palette whatever the app is showing.
 */
function ThemeSwatch({ theme }: { theme: ThemeInfo }) {
  return (
    <span className="theme-swatch" data-theme={theme.kind} data-palette={theme.id} aria-hidden>
      <span className="theme-swatch-rail">
        <span className="theme-swatch-sheet-tab" />
      </span>
      <span className="theme-swatch-sheet">
        {SWATCH_LINES.map((line, index) => (
          <span key={line} className={index === 1 ? 'theme-swatch-row current' : 'theme-swatch-row'}>
            <SyntaxTokens line={line} knownVariables={SWATCH_VARIABLES} />
            {index === 1 && <span className="theme-swatch-caret" />}
          </span>
        ))}
      </span>
    </span>
  )
}

type ThemeCardsProps = {
  label: string
  themes: readonly ThemeInfo[]
  chosen: ThemeId
  onChoose: (id: ThemeId) => void
}

/** One row of theme cards: the light palettes or the dark ones. */
function ThemeCards({ label, themes, chosen, onChoose }: ThemeCardsProps) {
  return (
    <div className="settings-field top">
      <div className="settings-field-label theme-cards-label">{label}</div>
      <div className="theme-cards" role="group" aria-label={label}>
        {themes.map((theme) => (
          <button
            key={theme.id}
            type="button"
            className="theme-card"
            aria-pressed={chosen === theme.id}
            onClick={() => onChoose(theme.id)}
          >
            <span className="theme-card-frame">
              <ThemeSwatch theme={theme} />
            </span>
            <span className="theme-card-name">
              {theme.name}
              {chosen === theme.id && <CheckIcon size={12} strokeWidth={2.4} />}
            </span>
          </button>
        ))}
      </div>
    </div>
  )
}

type ShortcutRow = { keys: string; action: string }
type ShortcutGroup = { title: string; rows: ShortcutRow[] }

/**
 * The shortcut list (G6). The first group is the command registry's live
 * bindings, so it cannot drift from what the keys really do; ⌘K leads because
 * it reaches everything else. The rest are keys that belong to one control.
 */
function shortcutGroups(): ShortcutGroup[] {
  const apple = isApplePlatform()
  const bound = LIVE_COMMANDS.flatMap((command) =>
    command.shortcut ? [{ id: command.id, keys: formatShortcut(command.shortcut, apple), action: command.title }] : [],
  )
  // ⌘/ is not listed: it is what opened this list, and the button under it
  // ("Keyboard shortcuts ⌘/") already shows it.
  const listed = bound.filter((row) => row.id !== 'shortcuts.show')
  const anywhere = [...listed.filter((row) => row.id === 'palette.open'), ...listed.filter((row) => row.id !== 'palette.open')]
  return [
    {
      title: 'Anywhere',
      rows: anywhere.map(({ keys, action }) => ({ keys, action })),
    },
    {
      title: 'In the sheet filter',
      rows: [
        { keys: '↑↓', action: 'Move through sheets' },
        { keys: 'Enter', action: 'Open sheet' },
        { keys: 'Esc', action: 'Clear filter' },
      ],
    },
    {
      title: 'In the sheet',
      rows: [
        { keys: 'Tab', action: 'Accept the highlighted suggestion' },
        { keys: '↑↓', action: 'Move through suggestions' },
        { keys: 'Esc', action: 'Dismiss suggestions' },
        { keys: apple ? '⌘Z' : 'Ctrl+Z', action: 'Undo' },
        { keys: apple ? '⇧⌘Z' : 'Ctrl+Shift+Z', action: 'Redo' },
        { keys: apple ? '⌘-click' : 'Ctrl-click', action: 'Scrub the number on a line' },
      ],
    },
  ]
}

/**
 * Settings (G1-G6; Settings artboard, with the Light / Dark / Auto choice
 * and no accent row, per handoff decision 2). Under the mode, one row of
 * theme cards per palette the mode can paint: Light theme, Dark theme, or
 * both in Auto, which moves between the two with the system.
 *
 * Open while `uiStore.overlay === 'settings'`: the sidebar's Settings button,
 * ⌘, and the palette open it; Done, the close button, Esc and the scrim close
 * it. ⌘/ opens it with the keyboard shortcuts shown and scrolled into view.
 * Every choice applies at once, so there is nothing to confirm or cancel.
 *
 * About > What's new swaps the sections for the release notes, newest first;
 * the back button returns to them. The palette's "What's new in JotCalc" and the
 * launch popup's "Earlier releases" open Settings straight on that view.
 */
export function SettingsDialog({ open, ...props }: SettingsDialogProps) {
  if (!open) return null
  return <SettingsPanel {...props} />
}

function SettingsPanel({ actions, onClose }: Omit<SettingsDialogProps, 'open'>) {
  const titleId = useId()
  const shortcutsId = useId()
  const shortcutsRef = useRef<HTMLElement>(null)
  const [shortcutsOpen, setShortcutsOpen] = useState(() => useUiStore.getState().settingsSection === 'shortcuts')
  const [refreshFailed, setRefreshFailed] = useState(false)
  const [view, setView] = useState<'main' | 'whats-new'>(() =>
    useUiStore.getState().settingsSection === 'whats-new' ? 'whats-new' : 'main',
  )
  const previousViewRef = useRef(view)
  const backRef = useRef<HTMLButtonElement>(null)
  const whatsNewButtonRef = useRef<HTMLButtonElement>(null)
  const now = useNow()

  const mode = useThemeStore((state) => state.mode)
  const resolved = useThemeStore((state) => state.resolved)
  const lightTheme = useThemeStore((state) => state.lightTheme)
  const darkTheme = useThemeStore((state) => state.darkTheme)
  const setLightTheme = useThemeStore((state) => state.setLightTheme)
  const setDarkTheme = useThemeStore((state) => state.setDarkTheme)
  const font = useEditorPrefsStore((state) => state.font)
  const size = useEditorPrefsStore((state) => state.size)
  const setFont = useEditorPrefsStore((state) => state.setFont)
  const setSize = useEditorPrefsStore((state) => state.setSize)
  const sheetCount = useSheetsStore((state) => state.sheets.length)
  const rates = useRatesStore()
  const liveRates = useLiveRatesOn()

  const locale = typeof navigator === 'undefined' ? undefined : navigator.language
  const preview = useMemo(() => previewRows(locale), [locale])
  const groups = useMemo(() => shortcutGroups(), [])

  // Opened with ⌘/, or the list was just shown: bring it into view. Runs after
  // the Dialog child has called showModal, so the list has a layout.
  useLayoutEffect(() => {
    if (shortcutsOpen) shortcutsRef.current?.scrollIntoView?.({ block: 'nearest' })
  }, [shortcutsOpen])

  // Switching views moves focus with it: to Back on the release notes, and
  // back to the What's new button on returning.
  useLayoutEffect(() => {
    if (previousViewRef.current === view) return
    previousViewRef.current = view
    ;(view === 'whats-new' ? backRef : whatsNewButtonRef).current?.focus()
  }, [view])

  const refreshRates = async () => {
    const before = useRatesStore.getState().version
    setRefreshFailed(false)
    await useRatesStore.getState().refresh()
    setRefreshFailed(useRatesStore.getState().version === before)
  }

  const importFile = () => {
    // Step aside first: the imported file opens as a sheet in the editor, which
    // this dialog would otherwise cover.
    flushSync(onClose)
    actions.importSheet()
  }

  return (
    <Dialog label="Settings" className="settings-dialog" onClose={onClose}>
      <div className="settings-head">
        {view === 'whats-new' ? (
          <div className="settings-head-start">
            <button
              ref={backRef}
              type="button"
              className="dialog-close"
              aria-label="Back to settings"
              onClick={() => setView('main')}
            >
              <ChevronLeftIcon />
            </button>
            <h2 className="settings-title" id={titleId}>
              What's new
            </h2>
          </div>
        ) : (
          <h2 className="settings-title" id={titleId}>
            Settings
          </h2>
        )}
        <button type="button" className="dialog-close" aria-label="Close settings" onClick={onClose}>
          <CloseIcon />
        </button>
      </div>

      {view === 'whats-new' && (
        <div className="settings-body settings-whats-new">
          <ReleaseNotes releases={RELEASES} currentVersion={APP_VERSION} />
        </div>
      )}

      {/* Kept mounted behind What's new, so Back finds it as it was (the
          shortcut list still open); focus brings the What's new button into view. */}
      <div className="settings-body" hidden={view !== 'main'}>
        <section className="settings-section" aria-labelledby={`${titleId}-appearance`}>
          <h3 className="settings-section-label" id={`${titleId}-appearance`}>
            Appearance
          </h3>
          <div className="settings-field">
            <div className="settings-field-label">Theme</div>
            <div className="settings-field-control">
              <div className="pill-group" role="group" aria-label="Theme">
                {THEME_MODES.map((option) => (
                  <button
                    key={option.id}
                    type="button"
                    className="pill"
                    aria-pressed={mode === option.id}
                    onClick={() => actions.setTheme(option.id)}
                  >
                    {option.icon}
                    {option.label}
                  </button>
                ))}
              </div>
              {mode === 'auto' && <p className="theme-note">Matches your system, {resolved} right now.</p>}
            </div>
          </div>
          {/* Only the palettes the mode can paint: both rows in Auto. */}
          {mode !== 'dark' && (
            <ThemeCards
              label="Light theme"
              themes={LIGHT_THEMES}
              chosen={lightTheme}
              onChoose={(id) => isLightThemeId(id) && setLightTheme(id)}
            />
          )}
          {mode !== 'light' && (
            <ThemeCards
              label="Dark theme"
              themes={DARK_THEMES}
              chosen={darkTheme}
              onChoose={(id) => isDarkThemeId(id) && setDarkTheme(id)}
            />
          )}
        </section>

        <section className="settings-section" aria-labelledby={`${titleId}-editor`}>
          <h3 className="settings-section-label" id={`${titleId}-editor`}>
            Editor
          </h3>
          <div className="settings-field">
            <div className="settings-field-label">Typeface</div>
            <div className="pill-group" role="group" aria-label="Typeface">
              {TYPEFACES.map((option) => (
                <button
                  key={option.id}
                  type="button"
                  className="pill"
                  aria-pressed={font === option.id}
                  // Each name is set in its own face.
                  style={{ fontFamily: EDITOR_FONT_STACKS[option.id] }}
                  onClick={() => setFont(option.id)}
                >
                  {option.label}
                </button>
              ))}
            </div>
          </div>
          <div className="settings-field">
            <div className="settings-field-label">Text size</div>
            <div className="stepper" role="group" aria-label="Text size">
              <button
                type="button"
                className="stepper-button smaller"
                aria-label="Decrease text size"
                disabled={size <= EDITOR_SIZE_MIN}
                onClick={() => setSize(size - 1)}
              >
                A−
              </button>
              <output className="stepper-value" aria-live="polite">
                {size} px
              </output>
              <button
                type="button"
                className="stepper-button larger"
                aria-label="Increase text size"
                disabled={size >= EDITOR_SIZE_MAX}
                onClick={() => setSize(size + 1)}
              >
                A+
              </button>
            </div>
          </div>
          <div className="settings-field top">
            <div className="settings-field-label muted">Preview</div>
            <div className="settings-preview" aria-label="Preview of the editor text">
              {preview.rows.map((row) => (
                <div key={row.line} className="preview-row">
                  <span className="preview-expression">
                    <SyntaxTokens line={row.line} knownVariables={preview.variables} />
                  </span>
                  <span className="preview-number">{row.number}</span>
                  <span className="preview-unit">{row.unit}</span>
                </div>
              ))}
            </div>
          </div>
        </section>

        <section className="settings-section" aria-labelledby={`${titleId}-data`}>
          <h3 className="settings-section-label" id={`${titleId}-data`}>
            Data
          </h3>
          <div className="settings-data-row">
            <div className="settings-data-text">
              <div className="settings-data-title">{sheetCountLabel(sheetCount)}</div>
              <div className="settings-data-note">
                Sheets are saved on this Mac and included in Lusko's settings backup.
              </div>
            </div>
            <button type="button" className="dialog-button" onClick={importFile}>
              Import…
            </button>
            <button type="button" className="dialog-button" onClick={() => actions.exportAll()}>
              Export all…
            </button>
          </div>
          <div className="settings-data-row">
            <div className="settings-data-text">
              <div className="settings-data-title">Exchange rates</div>
              <div className="settings-data-note rates-line" aria-live="polite">
                {liveRates
                  ? ratesLine(
                      { updatedAt: rates.updatedAt, stale: rates.stale, refreshing: rates.refreshing, failed: refreshFailed },
                      now,
                    )
                  : "Live rates are turned off in Lusko's settings."}
              </div>
              <div className="settings-data-note">
                <RatesAttribution full />
              </div>
            </div>
            <button
              type="button"
              className="dialog-button"
              disabled={!liveRates || rates.refreshing}
              onClick={() => void refreshRates()}
            >
              Refresh now
            </button>
          </div>
          <div className="settings-data-row">
            <div className="settings-data-text">
              <div className="settings-data-title">Start clean</div>
              <div className="settings-data-note">Delete every sheet and setting. You can export a backup first.</div>
            </div>
            <button
              type="button"
              className="dialog-button"
              onClick={() => useUiStore.getState().openOverlay('start-clean')}
            >
              Start clean…
            </button>
          </div>
        </section>

        <section className="settings-section" aria-labelledby={`${titleId}-about`}>
          <h3 className="settings-section-label" id={`${titleId}-about`}>
            About
          </h3>
          <div className="settings-data-row">
            <div className="settings-data-text">
              <div className="settings-data-title">Version {APP_VERSION}</div>
              {CURRENT_RELEASE?.date && (
                <div className="settings-data-note">Released {formatReleaseDate(CURRENT_RELEASE.date, locale)}.</div>
              )}
            </div>
            <button
              ref={whatsNewButtonRef}
              type="button"
              className="dialog-button"
              onClick={() => setView('whats-new')}
            >
              What's new
            </button>
          </div>
          <div className="settings-data-row">
            <div className="settings-data-text">
              <div className="settings-data-title">About using JotCalc</div>
              <div className="settings-data-note">No warranty, your data and backups, privacy.</div>
            </div>
            <button type="button" className="dialog-button" onClick={actions.showTerms}>
              Read
            </button>
          </div>
          <div className="settings-data-row">
            <div className="settings-data-text">
              <div className="settings-data-title">App log</div>
              <div className="settings-data-note">Errors and events on this device. No sheet text.</div>
            </div>
            <button type="button" className="dialog-button" onClick={() => useUiStore.getState().openOverlay('app-log')}>
              View log
            </button>
          </div>
          {reportAvailable() && (
            <div className="settings-data-row">
              <div className="settings-data-text">
                <div className="settings-data-title">Report a problem</div>
                <div className="settings-data-note">Something wrong, or an idea. You see what is sent first.</div>
              </div>
              <button type="button" className="dialog-button" onClick={actions.reportProblem}>
                Report a problem
              </button>
            </div>
          )}
        </section>

        {shortcutsOpen && (
          <section
            className="settings-section settings-shortcuts"
            id={shortcutsId}
            ref={shortcutsRef}
            aria-labelledby={`${titleId}-shortcuts`}
          >
            <h3 className="settings-section-label" id={`${titleId}-shortcuts`}>
              Keyboard shortcuts
            </h3>
            {groups.map((group) => (
              <div key={group.title} className="shortcut-group">
                <h4 className="shortcut-group-title">{group.title}</h4>
                <ul className="shortcut-list">
                  {group.rows.map((row) => (
                    <li key={row.keys} className="shortcut-row">
                      <span className="shortcut-action">{row.action}</span>
                      <kbd className="shortcut-keys">{row.keys}</kbd>
                    </li>
                  ))}
                </ul>
              </div>
            ))}
          </section>
        )}
      </div>

      <div className="settings-foot">
        {view === 'whats-new' ? (
          <span />
        ) : (
          <button
            type="button"
            className="shortcuts-toggle"
            aria-expanded={shortcutsOpen}
            aria-controls={shortcutsOpen ? shortcutsId : undefined}
            onClick={() => setShortcutsOpen((value) => !value)}
          >
            <span>Keyboard shortcuts</span>
            <kbd className="kbd-hint">{shortcutLabel('shortcuts.show')}</kbd>
          </button>
        )}
        <button type="button" className="primary-button" onClick={onClose}>
          Done
        </button>
      </div>
    </Dialog>
  )
}
