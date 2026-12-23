// One upload attempt, handled per the intake service response table. The signature is made here, at send time, so a report that waited in the queue still passes.
import { signUpload } from './sign';
import type { UploadConfig } from './types';

export type SendResult =
  /** 201 (new number) or 200 (identical body already stored): show the ID, drop it from the queue. */
  | { kind: 'sent'; id: string; duplicate: boolean }
  /** 400/413 (cannot succeed, tell the user) or a second 401 (final). */
  | { kind: 'rejected'; status: number; reason: 'malformed' | 'too_large' | 'unauthorized'; message: string }
  /** 429, 5xx, no answer: keep it queued and try later. */
  | { kind: 'retry'; status: number | null; retryAfterSec: number | null; message: string };

export interface SendDeps {
  fetch?: typeof fetch;
  /** Unix seconds. Injected by tests. */
  nowSec?: () => number;
}

const unauthorized = (): SendResult => ({ kind: 'rejected', status: 401, reason: 'unauthorized', message: 'The report server did not accept this app\'s credentials.' });

async function jsonOf(res: Response): Promise<Record<string, unknown>> {
  try {
    const v: unknown = await res.json();
    return v && typeof v === 'object' ? (v as Record<string, unknown>) : {};
  } catch {
    return {};
  }
}

export async function sendEnvelope(cfg: UploadConfig, envelope: Uint8Array, deps: SendDeps = {}): Promise<SendResult> {
  const doFetch = deps.fetch ?? fetch;
  const nowSec = deps.nowSec ?? (() => Math.floor(Date.now() / 1000));
  let timestamp = nowSec();
  for (let attempt = 0; attempt < 2; attempt++) {
    let res: Response;
    try {
      const signature = await signUpload(cfg.signingKey, cfg.app, timestamp, envelope);
      res = await doFetch(cfg.endpoint, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/octet-stream',
          'X-Report-App': cfg.app,
          'X-Report-Timestamp': String(timestamp),
          'X-Report-Signature': signature,
        },
        body: envelope as BodyInit,
      });
    } catch (e) {
      return { kind: 'retry', status: null, retryAfterSec: null, message: e instanceof Error ? e.message : 'network error' };
    }
    const body = await jsonOf(res);
    if (res.status === 201 || res.status === 200) {
      if (typeof body.id === 'string' && body.id) return { kind: 'sent', id: body.id, duplicate: res.status === 200 };
      return { kind: 'retry', status: res.status, retryAfterSec: null, message: 'The server accepted the report but sent no ID.' };
    }
    if (res.status === 401) {
      // Retry once with the server's clock; a second 401 (or no serverTime) is final.
      if (attempt === 0 && typeof body.serverTime === 'number' && Number.isFinite(body.serverTime)) {
        timestamp = Math.floor(body.serverTime);
        continue;
      }
      return unauthorized();
    }
    if (res.status === 400) return { kind: 'rejected', status: 400, reason: 'malformed', message: 'The report server could not read this report.' };
    if (res.status === 413) return { kind: 'rejected', status: 413, reason: 'too_large', message: 'This report is too large to send. Try removing the screenshot.' };
    const ra = Number(res.headers.get('Retry-After'));
    return {
      kind: 'retry',
      status: res.status,
      retryAfterSec: Number.isFinite(ra) && ra > 0 ? ra : null,
      message: res.status === 429 ? 'Too many reports right now.' : `The report server is not available (${res.status}).`,
    };
  }
  return unauthorized();
}
