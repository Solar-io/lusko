// Shared types and the build-time config.

export type ReportKind = 'bug' | 'feature';

export interface Category { id: string; label: string }

/** Everything an app sets at build time. Leave the upload fields empty (a source build) and the reporter never contacts a server. */
export interface ReporterConfig {
  /** App name, `^[a-z0-9_-]{1,40}$`. Sent as X-Report-App and written to report.json. */
  app: string;
  appVersion: string;
  commit: string;
  /** Full upload URL, e.g. `https://reports.example.invalid/v1/reports`. */
  endpoint?: string;
  /** The app's public key, base64 (32 bytes, X25519). */
  publicKey?: string;
  /** Key ID 1..255 that goes in the envelope header. */
  keyId?: number;
  /** HMAC signing key, 64 hex chars. Build secret; never commit it. */
  signingKey?: string;
  /** The app's own category list. The first is the default. */
  categories: Category[];
  /** Link to the privacy note, shown in the dialog (public apps). */
  privacyUrl?: string;
  /** Context for context.json. Called when the report is opened, so it reflects the moment of the report. */
  collectContext?: () => Record<string, unknown> | Promise<Record<string, unknown>>;
  /** Extra files, e.g. commands.json. Only names in `extrasAllowList` are attached; anything else is dropped. */
  collectExtras?: () => Record<string, Uint8Array | string> | Promise<Record<string, Uint8Array | string>>;
  extrasAllowList?: string[];
  /** Replace the default DOM screenshot (a game would read its WebGL canvas here). */
  capture?: () => Promise<Screenshot>;
  /** Defaults to the user agent string. */
  platform?: string;
  /** The dialog has closed (sent, cancelled or Escape). An app that paused something while the dialog was up resumes it here. */
  onClose?: () => void;
  /** A report left the dialog for the server or the queue: `queued` is true when the server did not answer and it waits in the outbox. */
  onSent?: (r: { queued: boolean }) => void;
}

export interface Screenshot { png: Uint8Array; width: number; height: number }

export interface UploadConfig { endpoint: string; app: string; publicKey: string; keyId: number; signingKey: string }

/** The upload settings if every one is present and well-formed, else null (the reporter then only offers the fallbacks). */
export function uploadConfig(c: ReporterConfig): UploadConfig | null {
  const { endpoint, publicKey, keyId, signingKey } = c;
  if (!endpoint || !publicKey || !signingKey || keyId === undefined) return null;
  if (!Number.isInteger(keyId) || keyId < 1 || keyId > 255) return null;
  if (!/^[a-z0-9_-]{1,40}$/.test(c.app)) return null;
  if (!/^[0-9a-fA-F]{64}$/.test(signingKey)) return null;
  return { endpoint, app: c.app, publicKey, keyId, signingKey };
}

export interface ReportManifest {
  schema: 'report/2';
  app: string;
  appVersion: string;
  commit: string;
  kind: ReportKind;
  category: string;
  createdAt: string;
  platform: string;
  email?: string;
}

/** What the user produced in the dialog. */
export interface Submission {
  kind: ReportKind;
  category: string;
  notes: string;
  email: string;
  /** The capture as sent. If the user redacted anything, redactions are burned in. */
  screenshot: Uint8Array | null;
  /** The capture with the user's marks and redactions, when there are any marks. */
  annotated: Uint8Array | null;
}
