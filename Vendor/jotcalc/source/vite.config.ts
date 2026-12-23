import { readFileSync } from 'node:fs'
import { type Plugin } from 'vite'
import { defineConfig } from 'vitest/config'
import react from '@vitejs/plugin-react'
import { fileURLToPath } from 'node:url'
import { reportSettingsFromEnv } from './report-env.ts'

// The build's version is package.json's, baked in at build time. The release
// step (scripts/release.sh) bumps it and writes the matching release into
// src/changelog.json, so the running build and its release notes agree.
const { version } = JSON.parse(readFileSync(new URL('./package.json', import.meta.url), 'utf8')) as {
  version: string
}

// Dev/preview port and the extra Host headers the dev server accepts come from
// the environment: JOTCALC_PORT, and JOTCALC_ALLOWED_HOSTS as a comma list.
const port = Number(process.env.JOTCALC_PORT ?? 5173)
const allowedHosts = process.env.JOTCALC_ALLOWED_HOSTS
  ? process.env.JOTCALC_ALLOWED_HOSTS.split(',').map((h) => h.trim()).filter(Boolean)
  : undefined

// Anonymous usage counts go to the cookie-free beacon only when a build is given its URL:
// JOTCALC_BEACON_URL. Unset, empty or "off" builds without it, so dev, test and e2e builds
// never post to the live endpoint. The jotcalc.io publish sets the live URL.
const beaconEnv = process.env.JOTCALC_BEACON_URL?.trim() ?? ''
const beaconUrl = beaconEnv === '' || beaconEnv === 'off' ? '' : beaconEnv

// The in-app problem reporter uploads only when a build is given all four JOTCALC_REPORT_*
// settings (report-env.ts); without them it only offers to copy the report text.
const reportSettings = reportSettingsFromEnv(process.env)

// Ship the project licence and third-party notices inside the built app, plus the
// licence texts that require redistribution (Apache-2.0 for Dexie, OFL for the fonts).
function licenseFiles(): Plugin {
  const files: [string, string][] = [
    ['LICENSE', 'LICENSE.txt'],
    ['NOTICE', 'NOTICE.txt'],
    ['node_modules/dexie/LICENSE', 'licenses/Dexie-Apache-2.0.txt'],
    ['node_modules/@fontsource/ibm-plex-sans/LICENSE', 'licenses/IBM-Plex-OFL.txt'],
  ]
  return {
    name: 'jotcalc-license-files',
    generateBundle() {
      for (const [from, to] of files) {
        this.emitFile({ type: 'asset', fileName: to, source: readFileSync(new URL(`./${from}`, import.meta.url), 'utf8') })
      }
    },
  }
}

// version.json, next to index.html, is how a running app learns that a newer
// build is published (useUpdateAvailable). Same version source as the bundle.
function versionFile(): Plugin {
  return {
    name: 'jotcalc-version-file',
    generateBundle() {
      this.emitFile({ type: 'asset', fileName: 'version.json', source: JSON.stringify({ version }) + '\n' })
    },
  }
}

export default defineConfig({
  plugins: [react(), licenseFiles(), versionFile()],
  define: {
    __APP_VERSION__: JSON.stringify(version),
    __BEACON_URL__: JSON.stringify(beaconUrl),
    __BEACON_APP__: JSON.stringify('jotcalc'),
    __REPORT_SETTINGS__: JSON.stringify(reportSettings),
  },
  resolve: {
    alias: { '@jotcalc/reporter': fileURLToPath(new URL('./vendor/reporter/src/index.ts', import.meta.url)) },
  },
  server: {
    host: '0.0.0.0',
    port,
    allowedHosts,
  },
  preview: {
    host: '0.0.0.0',
    port,
  },
  test: {
    globals: true,
    environment: 'jsdom',
    setupFiles: './vitest.setup.ts',
    exclude: ['node_modules', 'tests/e2e/**', '**/.*/**'],
  },
})
