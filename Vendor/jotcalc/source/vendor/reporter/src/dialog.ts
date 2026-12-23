// The review-before-send dialog: screenshot with annotate/redact tools, kind and category, notes, optional email, the list of what is attached, then Send.
// Send is the only way out: a build without upload settings never opens this dialog.
import { AnnotationStack, composeImages, drawShapes } from './annotate';
import type { Renderer, Tool } from './annotate';
import type { Category, ReportKind, Screenshot, Submission } from './types';

export const EMAIL_LABEL = 'Email (optional)';
export const EMAIL_HELP = 'Only used to follow up on this report.';

export interface SendOutcome { ok: boolean; message: string }

export interface DialogOptions {
  app: string;
  categories: Category[];
  screenshot: Screenshot | null;
  /** Why there is no screenshot, when `screenshot` is null. */
  captureProblem?: string;
  /** What will be attached besides the screenshot and notes: the context.json content (shown in full, as it will be sent) and the extra files (name and size). */
  context: Record<string, unknown> | null;
  extraFiles: { name: string; size: number }[];
  privacyUrl?: string;
  onSend(s: Submission): Promise<SendOutcome>;
  onClose?(): void;
  render?: Renderer;
  doc?: Document;
}

export interface ReportDialog {
  root: HTMLElement;
  close(): void;
  /** Escape closes, Cmd/Ctrl+Enter sends. For an app that must keep keys from the page behind and so hands them here itself; true when the key was used. */
  handleKey(e: KeyboardEvent): boolean;
}

const CSS = `.rpt-back{position:fixed;inset:0;background:rgba(0,0,0,.55);z-index:2147483000;display:flex;align-items:center;justify-content:center;font:14px system-ui,sans-serif}
.rpt{background:#1b1d22;color:#eee;border-radius:10px;padding:16px;width:min(760px,96vw);max-height:94vh;overflow:auto;display:grid;gap:10px}
.rpt h2{margin:0;font-size:16px}.rpt label{display:grid;gap:4px}.rpt small{color:#9aa}.rpt textarea,.rpt input[type=email],.rpt select{background:#111;color:#eee;border:1px solid #444;border-radius:6px;padding:6px;font:inherit}
.rpt textarea{min-height:90px}.rpt .rpt-shot{position:relative;line-height:0;border:1px solid #444}.rpt .rpt-shot img,.rpt .rpt-shot canvas{width:100%;height:auto;display:block}.rpt .rpt-shot canvas{position:absolute;inset:0;cursor:crosshair}
.rpt .rpt-row{display:flex;gap:8px;flex-wrap:wrap;align-items:center}.rpt button{background:#2d6cdf;color:#fff;border:0;border-radius:6px;padding:7px 12px;font:inherit;cursor:pointer}.rpt button.rpt-sub{background:#333}.rpt button[aria-pressed=true]{outline:2px solid #ff2d87}
.rpt button:disabled{opacity:.5}.rpt .rpt-status{min-height:1.2em}.rpt ul{margin:0;padding-left:18px}.rpt pre{margin:4px 0 0;padding:6px;background:#111;border:1px solid #444;border-radius:6px;max-height:200px;overflow:auto;white-space:pre-wrap;word-break:break-word;font:12px ui-monospace,monospace}`;

function el<K extends keyof HTMLElementTagNameMap>(doc: Document, tag: K, props: Partial<HTMLElementTagNameMap[K]> & { class?: string } = {}, kids: (Node | string)[] = []): HTMLElementTagNameMap[K] {
  const e = doc.createElement(tag);
  const { class: cls, ...rest } = props;
  if (cls) e.className = cls;
  Object.assign(e, rest);
  for (const k of kids) e.append(k);
  return e;
}

export function openReportDialog(o: DialogOptions): ReportDialog {
  const doc = o.doc ?? document;
  const stack = new AnnotationStack();
  let tool: Tool = 'rect';
  let kind: ReportKind = 'bug';
  let sending = false;
  let finished = false;

  const back = el(doc, 'div', { class: 'rpt-back' });
  const root = el(doc, 'div', { class: 'rpt' });
  root.setAttribute('role', 'dialog');
  root.setAttribute('aria-modal', 'true');
  root.setAttribute('aria-label', 'Send a report');
  back.append(el(doc, 'style', { textContent: CSS }), root);

  const kindSel = el(doc, 'select', { name: 'kind' });
  kindSel.append(el(doc, 'option', { value: 'bug', textContent: 'Bug' }), el(doc, 'option', { value: 'feature', textContent: 'Feature request' }));
  const catSel = el(doc, 'select', { name: 'category' });
  for (const c of o.categories) catSel.append(el(doc, 'option', { value: c.id, textContent: c.label }));
  const notes = el(doc, 'textarea', { name: 'notes', placeholder: 'What happened, or what would you like?' });
  const email = el(doc, 'input', { type: 'email', name: 'email', autocomplete: 'email' });
  const status = el(doc, 'div', { class: 'rpt-status' });
  status.setAttribute('role', 'status');
  const includeShot = el(doc, 'input', { type: 'checkbox', name: 'includeScreenshot', checked: true });
  const includeRow = el(doc, 'label', {}, [includeShot, 'Include the screenshot']);
  includeRow.style.display = 'none';

  // Screenshot and drawing layer
  const shotBox = el(doc, 'div', { class: 'rpt-shot' });
  let overlay: HTMLCanvasElement | null = null;
  let shotUrl: string | null = null;
  if (o.screenshot) {
    const { png, width, height } = o.screenshot;
    shotUrl = typeof URL.createObjectURL === 'function' ? URL.createObjectURL(new Blob([png as BlobPart], { type: 'image/png' })) : '';
    const img = el(doc, 'img', { alt: 'Screenshot of the page you are reporting', src: shotUrl });
    overlay = el(doc, 'canvas', { width, height });
    shotBox.append(img, overlay);
  } else {
    shotBox.append(el(doc, 'small', { textContent: o.captureProblem ? `No screenshot: ${o.captureProblem}` : 'No screenshot was captured.' }));
  }
  const redraw = (preview?: { tool: Tool; x0: number; y0: number; x1: number; y1: number }) => {
    const ctx = overlay?.getContext('2d');
    if (!overlay || !ctx) return;
    ctx.clearRect(0, 0, overlay.width, overlay.height);
    drawShapes(ctx, preview ? [...stack.shapes, preview] : stack.shapes, Math.max(1, overlay.width / 800));
  };
  if (overlay) {
    const pt = (e: PointerEvent) => {
      const r = (overlay as HTMLCanvasElement).getBoundingClientRect();
      const sx = r.width ? (overlay as HTMLCanvasElement).width / r.width : 1;
      const sy = r.height ? (overlay as HTMLCanvasElement).height / r.height : 1;
      return { x: (e.clientX - r.left) * sx, y: (e.clientY - r.top) * sy };
    };
    let start: { x: number; y: number } | null = null;
    overlay.addEventListener('pointerdown', (e) => { start = pt(e); });
    overlay.addEventListener('pointermove', (e) => { if (start) { const p = pt(e); redraw({ tool, x0: start.x, y0: start.y, x1: p.x, y1: p.y }); } });
    overlay.addEventListener('pointerup', (e) => {
      if (!start) return;
      const p = pt(e);
      stack.add({ tool, x0: start.x, y0: start.y, x1: p.x, y1: p.y });
      start = null;
      redraw();
      refreshTools();
    });
  }

  const toolBtns = (['rect', 'arrow', 'redact'] as const).map((t) => {
    const b = el(doc, 'button', { type: 'button', class: 'rpt-sub', textContent: t === 'rect' ? 'Box' : t === 'arrow' ? 'Arrow' : 'Black out' });
    b.dataset.tool = t;
    b.addEventListener('click', () => { tool = t; refreshTools(); });
    return b;
  });
  const undo = el(doc, 'button', { type: 'button', class: 'rpt-sub', textContent: 'Undo' });
  undo.dataset.action = 'undo';
  undo.addEventListener('click', () => { stack.undo(); redraw(); refreshTools(); });
  function refreshTools() {
    toolBtns.forEach((b) => b.setAttribute('aria-pressed', String(b.dataset.tool === tool)));
    undo.disabled = !stack.canUndo;
  }
  refreshTools();

  // What is attached
  const attached = el(doc, 'ul', { class: 'rpt-attached' });
  const refreshAttached = () => {
    attached.replaceChildren();
    const add = (t: string) => attached.append(el(doc, 'li', { textContent: t }));
    add('Your notes');
    if (o.screenshot && (kind === 'bug' || includeShot.checked)) add(stack.count ? 'Screenshot, plus a marked-up copy (anything you blacked out is blacked out in both)' : 'Screenshot');
    const keys = o.context ? Object.keys(o.context) : [];
    if (o.context && keys.length) {
      const li = el(doc, 'li', { textContent: `App context: ${keys.join(', ')}` });
      const shown = el(doc, 'details', { class: 'rpt-context' }, [el(doc, 'summary', { textContent: 'Show exactly what is in it' }), el(doc, 'pre', { textContent: JSON.stringify(o.context, null, 2) })]);
      li.append(shown);
      attached.append(li);
    }
    for (const f of o.extraFiles) add(`File: ${f.name} (${f.size} bytes)`);
    if (email.value.trim()) add('Your email address (inside the encrypted report only)');
  };
  email.addEventListener('input', refreshAttached);
  includeShot.addEventListener('change', refreshAttached);
  kindSel.addEventListener('change', () => {
    kind = kindSel.value as ReportKind;
    includeRow.style.display = kind === 'feature' && o.screenshot ? '' : 'none';
    refreshAttached();
  });
  refreshAttached();

  const privacy = o.privacyUrl ? el(doc, 'a', { href: o.privacyUrl, textContent: 'What is sent, and who can read it', target: '_blank', rel: 'noopener noreferrer' }) : null;

  // Actions
  const send = el(doc, 'button', { type: 'button', textContent: 'Send' });
  send.dataset.action = 'send';
  const cancel = el(doc, 'button', { type: 'button', class: 'rpt-sub', textContent: 'Cancel' });
  cancel.dataset.action = 'cancel';

  const read = async (): Promise<Submission> => {
    const base = { kind, category: catSel.value, notes: notes.value, email: email.value.trim() };
    if (!o.screenshot || (kind === 'feature' && !includeShot.checked)) return { ...base, screenshot: null, annotated: null };
    const { screenshot, annotated } = await composeImages(o.screenshot.png, stack.shapes, o.render);
    return { ...base, screenshot, annotated };
  };
  const say = (m: string) => { status.textContent = m; };

  let closed = false;
  const close = () => {
    if (closed) return;
    closed = true;
    if (shotUrl && typeof URL.revokeObjectURL === 'function') URL.revokeObjectURL(shotUrl);
    doc.removeEventListener('keydown', onKey, true);
    back.remove();
    o.onClose?.();
  };
  const doSend = async () => {
    if (sending || finished) return;
    sending = true; send.disabled = true; say('Sending...');
    try {
      const out = await o.onSend(await read());
      say(out.message);
      if (out.ok) { finished = true; cancel.textContent = 'Close'; send.style.display = 'none'; }
    } catch (e) {
      say(e instanceof Error ? e.message : 'Something went wrong.');
    } finally {
      sending = false; send.disabled = false;
    }
  };
  send.addEventListener('click', () => void doSend());
  cancel.addEventListener('click', close);
  function handleKey(e: KeyboardEvent): boolean {
    if (closed) return false;
    if (e.key === 'Escape') { e.stopPropagation(); close(); return true; }
    if (e.key === 'Enter' && (e.metaKey || e.ctrlKey)) { e.preventDefault(); void doSend(); return true; }
    return false;
  }
  function onKey(e: KeyboardEvent) { handleKey(e); }
  doc.addEventListener('keydown', onKey, true);

  const actions = el(doc, 'div', { class: 'rpt-row' }, [send, cancel]);
  root.append(
    el(doc, 'h2', { textContent: `Report a problem or idea (${o.app})` }),
    shotBox,
    ...(overlay ? [el(doc, 'div', { class: 'rpt-row' }, [...toolBtns, undo])] : []),
    el(doc, 'div', { class: 'rpt-row' }, [el(doc, 'label', {}, ['Type', kindSel]), el(doc, 'label', {}, ['Category', catSel]), includeRow]),
    el(doc, 'label', {}, ['Notes', notes]),
    el(doc, 'label', {}, [EMAIL_LABEL, email, el(doc, 'small', { textContent: EMAIL_HELP })]),
    el(doc, 'div', {}, [el(doc, 'strong', { textContent: 'This will be sent:' }), attached]),
    ...(privacy ? [privacy] : []),
    status,
    actions,
  );
  doc.body.append(back);
  notes.focus();
  return { root: back, close, handleKey };
}
