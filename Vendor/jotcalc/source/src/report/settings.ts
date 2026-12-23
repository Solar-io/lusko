// The problem reporter's build-time settings: the upload endpoint, the app's public key and key ID,
// and the request signing key. vite.config.ts bakes them in as `__REPORT_SETTINGS__` from the
// JOTCALC_REPORT_* variables (see report-env.ts). A build made without them has null here, and the
// reporter is unavailable: it contacts no server and the app shows no "Report a problem" entry.

export interface ReportSettings {
  endpoint: string
  publicKey: string
  keyId: number
  signingKey: string
}

/** The app name the drop box knows this app by. */
export const REPORT_APP = 'jotcalc'

declare const __REPORT_SETTINGS__: ReportSettings | null | undefined

/** The settings this build was given, or null for a build without them. */
export function reportSettings(): ReportSettings | null {
  return typeof __REPORT_SETTINGS__ === 'undefined' ? null : __REPORT_SETTINGS__
}

/** True when this build can send reports. False: the app hides every "Report a problem" entry point. */
export function reportAvailable(): boolean {
  return reportSettings() !== null
}
