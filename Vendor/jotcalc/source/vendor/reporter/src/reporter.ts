// Ties it together: open the dialog, build + seal on Send, upload at send time, queue on failure, resend later.
import { buildBundle, BundleError, filterExtras } from './bundle';
import { captureDom } from './capture';
import { openReportDialog } from './dialog';
import type { ReportDialog, SendOutcome } from './dialog';
import { IdbOutboxStore, Outbox, OutboxFullError } from './outbox';
import type { FlushOutcome } from './outbox';
import { sealEnvelope } from './seal';
import { uploadConfig } from './types';
import type { ReporterConfig, Screenshot, Submission } from './types';
import { sendEnvelope } from './upload';
import type { SendDeps, SendResult } from './upload';
import type { Renderer } from './annotate';

export interface ReporterDeps extends SendDeps {
  outbox?: Outbox;
  render?: Renderer;
  doc?: Document;
  win?: Window;
  now?: () => Date;
}

export interface Reporter {
  /** True when the build has upload settings. False: the reporter is unavailable, so apps should hide their report button. */
  readonly canUpload: boolean;
  /** Captures the page and opens the dialog. Resolves to null, doing nothing, when `canUpload` is false. */
  open(): Promise<ReportDialog | null>;
  /** Sends whatever is waiting in the outbox. Runs at start-up and when the browser goes back online. */
  flushOutbox(opts?: { force?: boolean }): Promise<FlushOutcome | null>;
  pendingCount(): Promise<number>;
  /** Hands a key to the open dialog (Escape closes, Cmd/Ctrl+Enter sends); false when none is open or the key is not one of those. */
  handleKey(e: KeyboardEvent): boolean;
  /** Cmd+Ctrl+B (macOS) or Ctrl+Alt+B (elsewhere) opens the dialog. Returns an uninstall function. */
  installShortcut(): () => void;
}

export function isReportShortcut(e: Pick<KeyboardEvent, 'code' | 'key' | 'metaKey' | 'ctrlKey' | 'altKey' | 'shiftKey'>, mac: boolean): boolean {
  const b = e.code === 'KeyB' || e.key.toLowerCase() === 'b';
  if (!b || e.shiftKey) return false;
  return mac ? e.metaKey && e.ctrlKey && !e.altKey : e.ctrlKey && e.altKey && !e.metaKey;
}

/** How often an open app retries queued reports. */
export const RETRY_INTERVAL_MS = 5 * 60_000;

export function createReporter(config: ReporterConfig, deps: ReporterDeps = {}): Reporter {
  const upload = uploadConfig(config);
  const win = deps.win ?? (typeof window === 'undefined' ? undefined : window);
  const outbox = deps.outbox ?? new Outbox(new IdbOutboxStore(undefined, `report-outbox-${config.app}`));
  const sendOne = (envelope: Uint8Array): Promise<SendResult> => sendEnvelope(upload as NonNullable<typeof upload>, envelope, deps);

  async function flushOutbox(opts: { force?: boolean } = {}): Promise<FlushOutcome | null> {
    if (!upload) return null;
    try {
      return await outbox.flush(sendOne, opts);
    } catch {
      return null; // no IndexedDB, or storage refused: nothing queued to send
    }
  }

  const notifySent = (queued: boolean): void => { try { config.onSent?.({ queued }); } catch { /* same */ } };

  let current: ReportDialog | null = null;
  let opening: Promise<ReportDialog> | null = null;

  /** One dialog at a time: asking again while one is open (or capturing) returns that one. */
  function open(): Promise<ReportDialog | null> {
    if (!upload) return Promise.resolve(null);
    if (current) return Promise.resolve(current);
    opening ??= openNew().then((d) => { current = d; return d; }).finally(() => { opening = null; });
    return opening;
  }

  async function openNew(): Promise<ReportDialog> {
    let screenshot: Screenshot | null = null;
    let captureProblem: string | undefined;
    try {
      screenshot = await (config.capture ?? (() => captureDom(deps.doc)))();
    } catch (e) {
      captureProblem = e instanceof Error ? e.message : 'capture failed';
    }
    let context: Record<string, unknown> | undefined;
    try { context = (await config.collectContext?.()) ?? undefined; } catch { /* the report is still useful without it */ }
    let extras: Record<string, Uint8Array | string> = {};
    try { extras = filterExtras(await config.collectExtras?.(), config.extrasAllowList); } catch { /* same */ }

    const onSend = async (s: Submission): Promise<SendOutcome> => {
      if (!upload) return { ok: false, message: 'This build cannot send reports.' };
      let envelope: Uint8Array;
      try {
        const { zip } = buildBundle({ config, submission: s, ...(context ? { context } : {}), extras, ...(deps.now ? { now: deps.now() } : {}) });
        envelope = await sealEnvelope(zip, upload.publicKey, upload.keyId);
      } catch (e) {
        return { ok: false, message: e instanceof BundleError ? e.message : 'Could not prepare the report.' };
      }
      const r = await sendOne(envelope);
      if (r.kind === 'sent') { notifySent(false); void flushOutbox(); return { ok: true, message: `Sent. Your report ID is ${r.id}.` }; }
      if (r.kind === 'rejected') return { ok: false, message: r.message };
      try {
        await outbox.enqueue(envelope, r.message, r.retryAfterSec);
      } catch (e) {
        return { ok: false, message: e instanceof OutboxFullError ? e.message : `Could not send it, and could not save it to send later (${r.message}).` };
      }
      notifySent(true);
      return { ok: true, message: 'Could not reach the report server. Your report is saved and will be sent when it is back.' };
    };

    return openReportDialog({
      app: config.app,
      categories: config.categories,
      screenshot,
      ...(captureProblem ? { captureProblem } : {}),
      context: context ?? null,
      extraFiles: Object.entries(extras).map(([name, v]) => ({ name, size: typeof v === 'string' ? new TextEncoder().encode(v).length : v.length })),
      ...(config.privacyUrl ? { privacyUrl: config.privacyUrl } : {}),
      onSend,
      onClose: () => { current = null; try { config.onClose?.(); } catch { /* the app's hook never breaks the dialog */ } },
      ...(deps.render ? { render: deps.render } : {}),
      ...(deps.doc ? { doc: deps.doc } : {}),
    });
  }

  function installShortcut(): () => void {
    if (!win || !upload) return () => {};
    const mac = /Mac|iPhone|iPad/.test(win.navigator.platform || win.navigator.userAgent);
    const onKey = (e: KeyboardEvent) => {
      if (!isReportShortcut(e, mac)) return;
      e.preventDefault();
      e.stopImmediatePropagation();
      if (!e.repeat) void open();
    };
    win.addEventListener('keydown', onKey, true);
    const onOnline = () => void flushOutbox();
    win.addEventListener('online', onOnline);
    void flushOutbox();
    // A server outage fires no 'online' event, so also retry on a timer while the app stays open.
    // The outbox's own backoff decides whether anything is actually due.
    const timers = typeof win.setInterval === 'function' ? win : globalThis;
    const timer = timers.setInterval(() => void flushOutbox(), RETRY_INTERVAL_MS);
    return () => {
      win.removeEventListener('keydown', onKey, true);
      win.removeEventListener('online', onOnline);
      timers.clearInterval(timer);
    };
  }

  return { canUpload: upload !== null, open, handleKey: (e) => current?.handleKey(e) ?? false, flushOutbox, pendingCount: () => outbox.count().catch(() => 0), installShortcut };
}
