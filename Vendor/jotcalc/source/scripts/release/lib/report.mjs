// Shared output and exit codes for the release gates.
// Exit codes: 0 every check passed; 1 at least one check found a violation; 2 a check could not run.
// A check that cannot run is never a pass.

export const EXIT_PASS = 0;
export const EXIT_FAIL = 1;
export const EXIT_ERROR = 2;

export function errorResult(name, err) {
  return { name, status: 'error', findings: [], warnings: [], message: err?.message ?? String(err) };
}

export function exitCodeFor(results) {
  if (results.some((r) => r.status === 'error')) return EXIT_ERROR;
  if (results.some((r) => r.status === 'fail')) return EXIT_FAIL;
  return EXIT_PASS;
}

const MAX_FINDINGS_SHOWN = 200;

/** Print one result. Findings never include secret values; digest hits say only which marker kind matched. */
export function printResult(result, { out = process.stdout, err = process.stderr } = {}) {
  const label = result.status.toUpperCase();
  const files = result.files !== undefined ? `, ${result.files} files` : '';
  out.write(`[${result.name}] ${label}${files}`);
  if (result.findings.length > 0) {
    const byRule = new Map();
    for (const f of result.findings) byRule.set(f.rule, (byRule.get(f.rule) ?? 0) + 1);
    const counts = [...byRule].map(([rule, n]) => `${rule} ${n}`).join(', ');
    out.write(` (${result.findings.length} finding${result.findings.length === 1 ? '' : 's'}: ${counts})`);
  }
  out.write('\n');
  if (result.message) out.write(`  error: ${result.message}\n`);
  for (const f of result.findings.slice(0, MAX_FINDINGS_SHOWN)) {
    out.write(`  ${f.path}  [${f.rule}]  ${f.detail}\n`);
  }
  if (result.findings.length > MAX_FINDINGS_SHOWN) {
    out.write(`  ... ${result.findings.length - MAX_FINDINGS_SHOWN} more (counts above cover all of them)\n`);
  }
  for (const w of result.warnings ?? []) {
    err.write(`\n!!! [${result.name}] ${w}\n\n`);
  }
}

/** Run a check, turning an exception into an error result rather than a silent pass. */
export async function guard(name, fn) {
  try {
    return await fn();
  } catch (err) {
    return errorResult(name, err);
  }
}
