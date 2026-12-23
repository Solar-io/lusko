// The offline outbox. Holds sealed envelopes only (ciphertext), so nothing readable waits in browser storage. The request is signed when it is sent, not here.
import type { SendResult } from './upload';

export const MAX_QUEUED_REPORTS = 10;

export interface QueuedMeta {
  id: string;
  createdAt: number; // ms
  bytes: number;
  /** `rejected`: the server refused the credentials twice; kept for a manual resend, skipped by automatic flushes. */
  state: 'queued' | 'rejected';
  attempts: number;
  /** ms; do not auto-send before this. */
  notBefore: number;
  lastError?: string;
}

export interface OutboxStore {
  meta(): Promise<QueuedMeta[]>;
  get(id: string): Promise<Uint8Array | null>;
  put(meta: QueuedMeta, bytes: Uint8Array): Promise<void>;
  remove(id: string): Promise<void>;
}

export class MemoryOutboxStore implements OutboxStore {
  private m = new Map<string, { meta: QueuedMeta; bytes: Uint8Array }>();
  async meta() { return [...this.m.values()].map((v) => ({ ...v.meta })); }
  async get(id: string) { return this.m.get(id)?.bytes ?? null; }
  async put(meta: QueuedMeta, bytes: Uint8Array) { this.m.set(meta.id, { meta: { ...meta }, bytes }); }
  async remove(id: string) { this.m.delete(id); }
}

export class OutboxFullError extends Error {
  constructor() { super(`${MAX_QUEUED_REPORTS} reports are already waiting to be sent.`); }
}

export interface FlushOutcome {
  /** Server IDs of reports delivered by this flush. */
  sent: string[];
  /** Reports the server refused for good (400/413) and that were therefore dropped, with the reason. */
  dropped: { id: string; message: string }[];
  /** Reports still waiting. */
  waiting: number;
}

export type SendFn = (envelope: Uint8Array) => Promise<SendResult>;

const backoffMs = (attempts: number): number => Math.min(3_600_000, 30_000 * 2 ** Math.min(attempts, 7));

export class Outbox {
  private flushing: Promise<FlushOutcome> | null = null;

  private readonly store: OutboxStore;
  private readonly now: () => number;

  constructor(store: OutboxStore, now: () => number = Date.now) {
    this.store = store;
    this.now = now;
  }

  list(): Promise<QueuedMeta[]> {
    return this.store.meta().then((l) => l.sort((a, b) => a.createdAt - b.createdAt));
  }

  async count(): Promise<number> { return (await this.store.meta()).length; }

  async enqueue(envelope: Uint8Array, lastError?: string, retryAfterSec?: number | null): Promise<QueuedMeta> {
    if ((await this.store.meta()).length >= MAX_QUEUED_REPORTS) throw new OutboxFullError();
    const t = this.now();
    const meta: QueuedMeta = {
      id: `q-${t.toString(36)}-${Math.random().toString(36).slice(2, 8)}`,
      createdAt: t, bytes: envelope.length, state: 'queued', attempts: 1,
      notBefore: t + (retryAfterSec ? retryAfterSec * 1000 : backoffMs(0)),
      ...(lastError ? { lastError } : {}),
    };
    await this.store.put(meta, envelope);
    return meta;
  }

  async discard(id: string): Promise<void> { await this.store.remove(id); }

  /** Sends every queued report that is due. Stops at the first retryable failure (the host is busy or away), so a down host is not hammered. */
  flush(send: SendFn, opts: { force?: boolean } = {}): Promise<FlushOutcome> {
    if (this.flushing) return this.flushing;
    this.flushing = this.runFlush(send, opts).finally(() => { this.flushing = null; });
    return this.flushing;
  }

  /** Manual resend of one report (also revives a `rejected` one). */
  async resend(id: string, send: SendFn): Promise<SendResult | null> {
    const meta = (await this.store.meta()).find((m) => m.id === id);
    const bytes = meta ? await this.store.get(id) : null;
    if (!meta || !bytes) return null;
    const r = await send(bytes);
    await this.apply(meta, r);
    return r;
  }

  private async apply(meta: QueuedMeta, r: SendResult): Promise<void> {
    if (r.kind === 'sent' || (r.kind === 'rejected' && r.reason !== 'unauthorized')) { await this.store.remove(meta.id); return; }
    const t = this.now();
    if (r.kind === 'rejected') {
      await this.store.put({ ...meta, state: 'rejected', attempts: meta.attempts + 1, lastError: r.message }, (await this.store.get(meta.id)) as Uint8Array);
      return;
    }
    const attempts = meta.attempts + 1;
    await this.store.put(
      { ...meta, state: 'queued', attempts, notBefore: t + (r.retryAfterSec ? r.retryAfterSec * 1000 : backoffMs(attempts)), lastError: r.message },
      (await this.store.get(meta.id)) as Uint8Array,
    );
  }

  private async runFlush(send: SendFn, opts: { force?: boolean }): Promise<FlushOutcome> {
    const out: FlushOutcome = { sent: [], dropped: [], waiting: 0 };
    for (const meta of await this.list()) {
      if (meta.state !== 'queued' || (!opts.force && meta.notBefore > this.now())) continue;
      const bytes = await this.store.get(meta.id);
      if (!bytes) { await this.store.remove(meta.id); continue; }
      const r = await send(bytes);
      await this.apply(meta, r);
      if (r.kind === 'sent') out.sent.push(r.id);
      else if (r.kind === 'rejected' && r.reason !== 'unauthorized') out.dropped.push({ id: meta.id, message: r.message });
      else if (r.kind === 'retry') break;
    }
    out.waiting = await this.count();
    return out;
  }
}

// IndexedDB adapter: database `report-outbox`, stores `meta` (id -> QueuedMeta) and `bytes` (id -> envelope), kept apart so counting never reads payloads.
export const OUTBOX_DB = 'report-outbox';

const wrap = <T>(req: IDBRequest<T>): Promise<T> => new Promise((resolve, reject) => {
  req.onsuccess = () => resolve(req.result);
  req.onerror = () => reject(req.error ?? new Error('IndexedDB request failed'));
});
const done = (tx: IDBTransaction): Promise<void> => new Promise((resolve, reject) => {
  tx.oncomplete = () => resolve();
  tx.onerror = () => reject(tx.error ?? new Error('IndexedDB transaction failed'));
  tx.onabort = () => reject(tx.error ?? new Error('IndexedDB transaction aborted (the browser may be out of space)'));
});

export class IdbOutboxStore implements OutboxStore {
  private opened: Promise<IDBDatabase> | null = null;

  /** `dbName` lets two apps on one origin keep separate queues. */
  private readonly factory: IDBFactory | undefined;
  private readonly dbName: string;

  constructor(factory: IDBFactory | undefined = typeof indexedDB === 'undefined' ? undefined : indexedDB, dbName = OUTBOX_DB) {
    this.factory = factory;
    this.dbName = dbName;
  }

  private open(): Promise<IDBDatabase> {
    if (this.factory === undefined) return Promise.reject(new Error('this browser has no IndexedDB'));
    if (this.opened === null) {
      const factory = this.factory;
      this.opened = new Promise<IDBDatabase>((resolve, reject) => {
        const req = factory.open(this.dbName, 1);
        req.onupgradeneeded = () => { req.result.createObjectStore('meta'); req.result.createObjectStore('bytes'); };
        req.onsuccess = () => resolve(req.result);
        req.onerror = () => reject(req.error ?? new Error('IndexedDB could not be opened'));
        req.onblocked = () => reject(new Error('IndexedDB is blocked by another tab'));
      });
      this.opened.catch(() => { this.opened = null; });
    }
    return this.opened;
  }

  async meta(): Promise<QueuedMeta[]> {
    const db = await this.open();
    return wrap<QueuedMeta[]>(db.transaction('meta', 'readonly').objectStore('meta').getAll());
  }

  async get(id: string): Promise<Uint8Array | null> {
    const db = await this.open();
    const v = await wrap<unknown>(db.transaction('bytes', 'readonly').objectStore('bytes').get(id));
    return v instanceof Uint8Array ? v : null;
  }

  async put(meta: QueuedMeta, bytes: Uint8Array): Promise<void> {
    const db = await this.open();
    const tx = db.transaction(['meta', 'bytes'], 'readwrite');
    tx.objectStore('bytes').put(bytes, meta.id);
    tx.objectStore('meta').put(meta, meta.id);
    await done(tx);
  }

  async remove(id: string): Promise<void> {
    const db = await this.open();
    const tx = db.transaction(['meta', 'bytes'], 'readwrite');
    tx.objectStore('meta').delete(id);
    tx.objectStore('bytes').delete(id);
    await done(tx);
  }
}
