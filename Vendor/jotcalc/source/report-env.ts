// Build-time settings of the in-app problem reporter, read from the environment by vite.config.ts.
// All four or none: a half-set build sends nothing and carries no key.
//
//   JOTCALC_REPORT_ENDPOINT  full upload URL of the report drop box
//   JOTCALC_REPORT_PUBKEY    the app's public key (base64)
//   JOTCALC_REPORT_KEY_ID    key ID, 1..255
//   JOTCALC_REPORT_HMAC      request signing key, 64 hex characters (a build secret: it only
//                            ever lives in the bundle of a build that was given it)
import type { ReportSettings } from './src/report/settings.ts'

/** The settings from the environment, or null when any is missing or malformed. Node only. */
export function reportSettingsFromEnv(env: Record<string, string | undefined>): ReportSettings | null {
  const endpoint = env.JOTCALC_REPORT_ENDPOINT?.trim()
  const publicKey = env.JOTCALC_REPORT_PUBKEY?.trim()
  const keyId = Number(env.JOTCALC_REPORT_KEY_ID?.trim())
  const signingKey = env.JOTCALC_REPORT_HMAC?.trim()
  if (!endpoint || !publicKey || !signingKey) return null
  if (!Number.isInteger(keyId) || keyId < 1 || keyId > 255) return null
  if (!/^[0-9a-fA-F]{64}$/.test(signingKey)) return null
  return { endpoint, publicKey, keyId, signingKey }
}
