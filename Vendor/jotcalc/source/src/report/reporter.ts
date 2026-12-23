/**
 * The in-app problem reporter: the vendored shared report package (vendor/reporter) wired to
 * JotCalc. "Report a problem" (Settings > About, the command palette, Ctrl+Alt+B or
 * Cmd+Ctrl+B) opens the package's dialog over a screenshot of the sheet. The dialog shows the
 * screenshot, with tools to black parts out, and lists every file that will go, before anything
 * is sent. Send seals the report to the app's public key and uploads it, or queues it in this
 * browser until the server answers.
 *
 * A build without all four JOTCALC_REPORT_* settings (see report-env.ts) sends nothing and
 * contacts no server: the reporter is unavailable and the app shows no "Report a problem" entry.
 *
 * What a report carries beyond what the person types: the app version, the platform, the window
 * size and the last few errors. The sheet's text is not attached; it is in the screenshot only,
 * which the person sees and can redact first.
 */

import { createReporter, IdbOutboxStore, Outbox, uploadConfig } from '@jotcalc/reporter'
import type { Reporter, ReporterConfig, ReporterDeps, Screenshot } from '@jotcalc/reporter'
import { APP_VERSION } from '../lib/appRelease'
import { ErrorTap } from './errorTap'
import { REPORT_APP, reportSettings } from './settings'
import type { ReportSettings } from './settings'

/** The report's categories. The first is the default. */
export const REPORT_CATEGORIES = [
  { id: 'calculation', label: 'A result is wrong or missing' },
  { id: 'units-rates', label: 'Units, dates or currency' },
  { id: 'editor', label: 'Editing and typing' },
  { id: 'sheets-data', label: 'Sheets, export, import or backup' },
  { id: 'appearance', label: 'Look, layout or phone' },
  { id: 'other', label: 'Something else' },
]

/** The settings the shared package takes: all four, or none. */
export function sharedUploadSettings(
  s: ReportSettings | null,
): Pick<ReporterConfig, 'endpoint' | 'publicKey' | 'keyId' | 'signingKey'> {
  return s === null ? {} : { endpoint: s.endpoint, publicKey: s.publicKey, keyId: s.keyId, signingKey: s.signingKey }
}

export interface JotCalcReporterDeps {
  win?: Window
  /** The build's upload settings; the build-time ones by default. Null: nothing is ever uploaded. */
  settings?: ReportSettings | null
  /** The shared package's own dependencies (fetch, outbox, document); tests set them. */
  shared?: ReporterDeps
  errors?: ErrorTap
  /** Replaces the page screenshot (a test has no layout to capture). */
  capture?: () => Promise<Screenshot>
}

export class JotCalcReporter {
  readonly win: Window
  readonly errors: ErrorTap
  readonly config: ReporterConfig
  readonly shared: Reporter
  private opening = false

  constructor(deps: JotCalcReporterDeps = {}) {
    this.win = deps.win ?? window
    this.errors = deps.errors ?? new ErrorTap()
    const settings = deps.settings === undefined ? reportSettings() : deps.settings
    const nav = this.win.navigator
    this.config = {
      app: REPORT_APP,
      appVersion: APP_VERSION,
      commit: 'unknown',
      categories: REPORT_CATEGORIES,
      ...sharedUploadSettings(settings),
      platform: nav.userAgent,
      ...(deps.capture ? { capture: deps.capture } : {}),
      collectContext: () => this.context(),
      onClose: () => {
        this.opening = false
      },
    }
    const outbox = deps.shared?.outbox ?? new Outbox(new IdbOutboxStore(undefined, `jotcalc-report-outbox`))
    this.shared = createReporter(this.config, { win: this.win, ...deps.shared, outbox })
  }

  /** True when this build can send reports (it was given all the upload settings). */
  get canUpload(): boolean {
    return uploadConfig(this.config) !== null
  }

  /** context.json: shown by name in the dialog's list of what will be sent. */
  private context(): Record<string, unknown> {
    const w = this.win
    return {
      app: REPORT_APP,
      version: APP_VERSION,
      platform: w.navigator.platform || null,
      userAgent: w.navigator.userAgent,
      language: w.navigator.language,
      online: w.navigator.onLine,
      viewport: { width: w.innerWidth, height: w.innerHeight, pixelRatio: w.devicePixelRatio || 1 },
      recentErrors: this.errors.entries,
    }
  }

  /** Opens the dialog. Asking again while one is open does nothing. */
  open(): void {
    if (this.opening || !this.canUpload) return
    this.opening = true
    void this.shared
      .open()
      .then((dialog) => {
        if (dialog === null) this.opening = false
      })
      .catch(() => {
        this.opening = false
      })
  }

  /** Listens for errors, the shortcut and the queue. Returns the uninstall function. */
  install(): () => void {
    const stopTap = this.errors.install(this.win)
    const stopShortcut = this.shared.installShortcut()
    const onKey = (e: KeyboardEvent) => {
      // While the dialog is up no key reaches the app behind it; the browser still types into the notes box.
      if (!this.opening) return
      this.shared.handleKey(e)
      e.stopImmediatePropagation()
    }
    this.win.addEventListener('keydown', onKey, { capture: true })
    return () => {
      this.win.removeEventListener('keydown', onKey, { capture: true })
      stopShortcut()
      stopTap()
    }
  }
}

let installed: JotCalcReporter | null = null

/** Starts the reporter for this page. Once; returns the instance. */
export function installReporter(deps?: JotCalcReporterDeps): JotCalcReporter {
  if (installed === null) {
    installed = new JotCalcReporter(deps)
    installed.install()
  }
  return installed
}

/** Opens the problem report dialog (installing the reporter on first use). */
export function reportProblem(): void {
  installReporter().open()
}
