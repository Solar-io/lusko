/**
 * The "About using JotCalc" notice: shown once on first run, and always reachable from
 * Settings > About. Each section states the term formally, then adds a short, lighter line.
 * DISCLAIMER.md at the repo root carries the same text for readers of the README.
 */

export type DisclaimerSection = {
  id: string
  /** The bold lead-in, e.g. "No warranty." */
  heading: string
  /** The formal term */
  term: string
  /** The short, lighter line that follows */
  light?: string
}

/** localStorage key set once the notice has been shown and dismissed. */
export const DISCLAIMER_SEEN_KEY = 'jotcalc-disclaimer-v1'

export const DISCLAIMER_CLOSING = 'By using JotCalc, you accept these terms.'
export const DISCLAIMER_CLOSING_LIGHT = 'Thanks for trying it. We hope it makes your day a little easier.'

/**
 * The sections of the notice. The usage section depends on the build: only a build made with a
 * usage endpoint (JOTCALC_BEACON_URL) sends anything, so only that build describes what it sends;
 * any other build says it sends nothing.
 */
export function disclaimerSections(usageBeaconConfigured: boolean): DisclaimerSection[] {
  return [
    {
      id: 'warranty',
      heading: 'No warranty.',
      term:
        'JotCalc is provided "as is", without warranty of any kind, express or implied, including fitness for a particular purpose. There is no guarantee that it works, keeps working, calculates correctly, or meets your needs.',
      light: "In other words: it's a side project we're sharing because it might be useful to you too.",
    },
    {
      id: 'support',
      heading: 'No support.',
      term:
        'No support, maintenance or updates are promised. You can report a problem or suggest an idea with "Report a Problem or Idea" in the Lusko menu; reports are read, but there is no commitment to reply, fix or respond within any timeframe.',
      light: 'We do read them, though. Good ideas have a way of showing up in the next version.',
    },
    {
      id: 'data',
      heading: 'Your data and backups.',
      term:
        "Your sheets are stored on this Mac, and you are solely responsible for backing them up. Software can fail, and an update, a bug or a mistake could damage or delete them. We do not keep copies of your data and cannot recover it.",
      light:
        'The Lusko settings backup includes your sheets, and Export all (Settings > Data) saves them on their own. Keep a copy somewhere safe and you are covered.',
    },
    {
      id: 'privacy',
      heading: 'Privacy.',
      term:
        'JotCalc has no account and no sync: your sheets never leave this Mac unless you export or back them up, and we cannot see what you write. It does fetch public exchange and crypto rates, which see your network address as any website would; you can turn that off in the Lusko settings. If you choose to send a problem report, you see everything in it first.',
      light: 'Your stuff is your stuff.',
    },
    usageBeaconConfigured
      ? {
          id: 'usage',
          heading: 'Basic usage information.',
          term:
            'This build sends basic, anonymous usage information: that the app was opened, and that a sheet showed a calculated value. It sets no cookies and never includes your sheets, what you type or anything that identifies you. Turn on Do Not Track in your browser to opt out.',
          light:
            'Honestly, we just want to know whether anyone uses the things we build, and whether they are worth more of our time.',
        }
      : {
          id: 'usage',
          heading: 'Basic usage information.',
          term: 'This build sends no usage information.',
        },
    {
      id: 'liability',
      heading: 'Limitation of liability.',
      term:
        'To the fullest extent permitted by law, the authors are not liable for any direct, indirect or consequential loss or damage, including loss of data, arising from your use of, or inability to use, JotCalc.',
    },
  ]
}

/** Whether this browser has already seen and dismissed the notice. Blocked storage counts as not seen. */
export function readDisclaimerSeen(): boolean {
  try {
    return localStorage.getItem(DISCLAIMER_SEEN_KEY) === '1'
  } catch {
    return false
  }
}

/** Remember that the notice was dismissed. Blocked storage is fine: it just shows again next time. */
export function writeDisclaimerSeen(): void {
  try {
    localStorage.setItem(DISCLAIMER_SEEN_KEY, '1')
  } catch {
    // Unpersisted is fine.
  }
}
