// Builds the plaintext zip (report.json, notes.md, screenshot.png, annotated.png, context.json, allow-listed extras).
import { makeZip } from './zip';
import type { ReporterConfig, ReportManifest, Submission } from './types';

const RESERVED = new Set(['report.json', 'notes.md', 'screenshot.png', 'annotated.png', 'context.json']);
const EXTRA_NAME = /^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$/;

export class BundleError extends Error {}

const enc = new TextEncoder();
const bytesOf = (v: Uint8Array | string): Uint8Array => (typeof v === 'string' ? enc.encode(v) : v);

export function defaultPlatform(): string {
  return typeof navigator !== 'undefined' && navigator.userAgent ? navigator.userAgent : 'unknown';
}

export function isPlausibleEmail(s: string): boolean {
  return s.length <= 254 && /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(s);
}

/** Keeps only the extras the app allow-listed (and that cannot overwrite a standard file or escape the zip). */
export function filterExtras(extras: Record<string, Uint8Array | string> | undefined, allow: readonly string[] | undefined): Record<string, Uint8Array | string> {
  const out: Record<string, Uint8Array | string> = {};
  if (!extras || !allow) return out;
  const ok = new Set(allow);
  for (const [name, data] of Object.entries(extras)) {
    if (ok.has(name) && EXTRA_NAME.test(name) && !RESERVED.has(name)) out[name] = data;
  }
  return out;
}

export interface BundleInput {
  config: ReporterConfig;
  submission: Submission;
  context?: Record<string, unknown>;
  extras?: Record<string, Uint8Array | string>;
  now?: Date;
}

export interface Bundle { zip: Uint8Array; manifest: ReportManifest; files: string[] }

export function buildBundle(input: BundleInput): Bundle {
  const { config, submission: s } = input;
  const now = input.now ?? new Date();
  if (s.kind === 'bug' && !s.screenshot) throw new BundleError('A bug report needs a screenshot.');
  const email = s.email.trim();
  if (email && !isPlausibleEmail(email)) throw new BundleError('That email address does not look right.');
  const manifest: ReportManifest = {
    schema: 'report/2',
    app: config.app,
    appVersion: config.appVersion,
    commit: config.commit,
    kind: s.kind,
    category: s.category,
    createdAt: now.toISOString(),
    platform: config.platform ?? defaultPlatform(),
    ...(email ? { email } : {}),
  };
  const entries: { name: string; data: Uint8Array }[] = [
    { name: 'report.json', data: enc.encode(JSON.stringify(manifest, null, 2)) },
    { name: 'notes.md', data: enc.encode(s.notes) },
  ];
  if (s.screenshot) entries.push({ name: 'screenshot.png', data: s.screenshot });
  if (s.annotated) entries.push({ name: 'annotated.png', data: s.annotated });
  if (input.context) entries.push({ name: 'context.json', data: enc.encode(JSON.stringify(input.context, null, 2)) });
  for (const [name, data] of Object.entries(filterExtras(input.extras, config.extrasAllowList))) entries.push({ name, data: bytesOf(data) });
  return { zip: makeZip(entries.map((e) => ({ ...e, modified: now }))), manifest, files: entries.map((e) => e.name) };
}
