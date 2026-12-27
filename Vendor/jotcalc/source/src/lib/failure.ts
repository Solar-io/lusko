/** Why the browser would not store or open something, and what the person can do about it. */
export type Failure = { why: string; next: string }

/** The error's name and the names inside it (Dexie wraps the browser's error in its own). */
function errorNames(error: unknown): string[] {
  const names: string[] = []
  let current = error
  while (typeof current === 'object' && current !== null && names.length < 4) {
    const { name, inner } = current as { name?: unknown; inner?: unknown }
    if (typeof name === 'string') names.push(name)
    current = inner
  }
  return names
}

export function failureReason(error: unknown): Failure {
  const names = errorNames(error)
  const has = (...wanted: string[]) => wanted.some((name) => names.includes(name))
  // Browsers leave out crypto.randomUUID on pages that are not https or localhost.
  const message = (error as { message?: unknown } | null | undefined)?.message
  if (typeof message === 'string' && message.includes('randomUUID')) {
    return {
      why: 'JotCalc needs a secure connection, and this page was opened without one.',
      next: 'Open it at an https address, or on localhost.',
    }
  }
  if (has('QuotaExceededError')) {
    return { why: 'This browser is out of storage space.', next: 'Free up space on the device, then reload the page.' }
  }
  if (has('VersionError')) {
    return {
      why: 'Your sheets were saved by a newer version of JotCalc.',
      next: 'Reload the page to get the latest version.',
    }
  }
  if (has('SecurityError', 'InvalidStateError', 'MissingAPIError')) {
    return {
      why: 'The browser is blocking storage for this site.',
      next: 'Allow site data for this site, or leave private browsing, then reload the page.',
    }
  }
  if (has('UnknownError', 'NotReadableError')) {
    return {
      why: 'The browser could not read or write its storage.',
      next: 'Close the browser, check the device has free space, then open JotCalc again.',
    }
  }
  return {
    why: `The browser reported an error (${names[names.length - 1] ?? 'unknown'}).`,
    next: 'Reload the page. If it happens again, check the app log.',
  }
}
