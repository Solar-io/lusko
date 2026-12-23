// Fails when a runtime (production) dependency has a licence outside the allow-list.
// The allow-list is scripts/release/licence-allowlist.json, shared with the release gate.
// Run through scripts/check.sh, or directly: node scripts/check-licenses.mjs
import { execFileSync } from 'node:child_process'
import { readFileSync } from 'node:fs'
import { join } from 'node:path'

const ALLOWED = new Set(
  JSON.parse(readFileSync(new URL('./release/licence-allowlist.json', import.meta.url), 'utf8')).allowedSpdx,
)

const listing = execFileSync('npm', ['ls', '--omit=dev', '--all', '--parseable', '--long'], {
  encoding: 'utf8',
  maxBuffer: 64 * 1024 * 1024,
})

const dirs = [...new Set(listing.split('\n').map((l) => l.split(':')[0]).filter((d) => d.includes('node_modules')))]
const bad = []
for (const dir of dirs) {
  const pkg = JSON.parse(readFileSync(join(dir, 'package.json'), 'utf8'))
  const raw = pkg.license ?? (Array.isArray(pkg.licenses) ? pkg.licenses.map((l) => l.type).join(' OR ') : undefined)
  const ids = String(raw ?? 'UNKNOWN').replace(/[()]/g, '').split(/\s+(?:OR|AND)\s+/)
  // "A OR B" passes when any alternative is allowed; "A AND B" is split too, so check them all below.
  const isAnd = /\sAND\s/.test(String(raw))
  const ok = isAnd ? ids.every((i) => ALLOWED.has(i)) : ids.some((i) => ALLOWED.has(i))
  if (!ok) bad.push(`${pkg.name}@${pkg.version}: ${raw ?? 'UNKNOWN'}`)
}

if (dirs.length === 0) {
  console.error('licence check: found no runtime dependencies (did npm ci run?)')
  process.exit(1)
}
if (bad.length) {
  console.error(`licence check: ${bad.length} runtime dependencies outside the allow-list:\n  ${bad.join('\n  ')}`)
  process.exit(1)
}
console.log(`licence check: ${dirs.length} runtime packages, all on the allow-list`)
