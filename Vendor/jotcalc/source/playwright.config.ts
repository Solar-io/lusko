import { defineConfig, devices } from '@playwright/test'

// The e2e suite serves the BUILT app (run `npm run build` first) on its own
// port, so it never tests a server that happens to be running already.
// Optional: JOTCALC_E2E_CHANNEL=chrome (or msedge) selects an installed browser.
const channel = process.env.JOTCALC_E2E_CHANNEL ? { channel: process.env.JOTCALC_E2E_CHANNEL } : {}
const port =Number(process.env.JOTCALC_E2E_PORT ?? 4173)

export default defineConfig({
  testDir: './tests/e2e',
  fullyParallel: true,
  forbidOnly: !!process.env.CI,
  retries: process.env.CI ? 2 : 0,
  workers: process.env.CI ? 1 : undefined,
  reporter: 'html',
  use: {
    baseURL: `http://localhost:${port}`,
    permissions: ['clipboard-read', 'clipboard-write'],
    trace: 'on-first-retry',
    screenshot: 'only-on-failure',
  },
  projects: [
    {
      // Every spec except the phone one, at a desktop window.
      // Runs Playwright's bundled Chromium (npx playwright install chromium).
      // JOTCALC_E2E_CHANNEL=chrome uses an installed Google Chrome instead.
      name: 'Desktop Chrome',
      testIgnore: /phone\.spec\.ts/,
      use: {
        ...devices['Desktop Chrome'],
        ...channel,
        viewport: { width: 1280, height: 720 },
        // Playwright starts headless Chrome with --hide-scrollbars, which
        // makes every scrollbar 0px wide. The app's scrollbars are 8px and
        // take layout space in a real window, and the ledger's value rule is
        // positioned from that width, so the tests run with scrollbars on.
        launchOptions: { ignoreDefaultArgs: ['--hide-scrollbars'] },
      },
    },
    {
      // The phone layout (M1-M7): a 390x844 touch screen, the MobileEditor
      // and MobileSheets artboards' size. Chrome's mobile emulation proves
      // layout, touch targets and the input pipeline; it has no on-screen
      // keyboard, so inputmode and the keyboard switch need a real phone.
      name: 'Phone Chrome',
      testMatch: /phone\.spec\.ts/,
      use: {
        ...channel,
        viewport: { width: 390, height: 844 },
        deviceScaleFactor: 3,
        isMobile: true,
        hasTouch: true,
      },
    },
  ],
  webServer: {
    // Serves the BUILT app: run `npm run build` first so dist/ is current.
    command: `npx --yes serve dist -s -l ${port}`,
    url: `http://localhost:${port}`,
    reuseExistingServer: false,
    timeout: 120000,
  },
})
