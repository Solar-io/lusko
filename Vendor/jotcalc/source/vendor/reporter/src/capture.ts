// Default screenshot: the browser draws a copy of the page itself (an SVG foreignObject), no screen-capture prompt and no dependency.
// Everything that reads the live page happens synchronously in `captureDom`'s first lines, so the picture is the moment it was called; only decoding is async.
// Limits: no :hover/:focus look, scroll offsets inside panels are lost, cross-origin images and fonts are not embedded, WebGL canvases must have a readable
// buffer (apps that use WebGL pass their own `capture` in the config), and Safari taints a canvas that has drawn a foreignObject image (capture then throws).
import type { Screenshot } from './types';

const XHTML_NS = 'http://www.w3.org/1999/xhtml';
const SKIP = new Set(['SCRIPT', 'NOSCRIPT', 'IFRAME', 'OBJECT', 'EMBED', 'AUDIO', 'VIDEO', 'LINK']);

function pageCss(doc: Document): string {
  let css = '';
  for (const sheet of Array.from(doc.styleSheets)) {
    try {
      for (const rule of Array.from(sheet.cssRules)) css += rule.cssText + '\n';
    } catch {
      /* cross-origin sheet: unreadable, skipped */
    }
  }
  return css;
}

/** Copies the live page into a detached tree: canvases become images, form values are baked in, scripts are dropped. */
export function snapshotPage(doc: Document): { markup: string; width: number; height: number } {
  const win = doc.defaultView as Window;
  const width = win.innerWidth;
  const height = win.innerHeight;
  const live = Array.from(doc.querySelectorAll('canvas, input, textarea, select'));
  const root = doc.documentElement.cloneNode(true) as HTMLElement;
  const copies = Array.from(root.querySelectorAll('canvas, input, textarea, select'));
  live.forEach((el, i) => {
    const copy = copies[i];
    if (!copy) return;
    if (el instanceof HTMLCanvasElement) {
      try {
        const img = doc.createElement('img');
        img.setAttribute('src', el.toDataURL('image/png'));
        img.setAttribute('style', `width:${el.clientWidth}px;height:${el.clientHeight}px;${copy.getAttribute('style') ?? ''}`);
        copy.replaceWith(img);
      } catch {
        /* tainted canvas: left blank */
      }
    } else if (el instanceof HTMLTextAreaElement) {
      copy.textContent = el.value;
    } else if (el instanceof HTMLInputElement) {
      copy.setAttribute('value', el.type === 'password' ? '' : el.value);
      if (el.checked) copy.setAttribute('checked', '');
    }
  });
  const kill: Element[] = [];
  root.querySelectorAll('*').forEach((n) => { if (SKIP.has(n.tagName)) kill.push(n); });
  kill.forEach((n) => n.remove());
  const style = doc.createElement('style');
  style.textContent = pageCss(doc);
  root.querySelector('head')?.appendChild(style);
  root.setAttribute('xmlns', XHTML_NS);
  const markup = new XMLSerializer().serializeToString(root);
  return { markup, width, height };
}

export async function captureDom(doc: Document = document): Promise<Screenshot> {
  const { markup, width, height } = snapshotPage(doc);
  const win = doc.defaultView as Window;
  const dpr = Math.max(1, win.devicePixelRatio || 1);
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="${width}" height="${height}"><foreignObject width="100%" height="100%">${markup}</foreignObject></svg>`;
  const img = new Image();
  await new Promise<void>((resolve, reject) => {
    img.onload = () => resolve();
    img.onerror = () => reject(new Error('the browser could not draw the page copy'));
    img.src = `data:image/svg+xml;charset=utf-8,${encodeURIComponent(svg)}`;
  });
  const canvas = doc.createElement('canvas');
  canvas.width = Math.round(width * dpr);
  canvas.height = Math.round(height * dpr);
  const ctx = canvas.getContext('2d');
  if (!ctx) throw new Error('no 2D canvas available');
  ctx.scale(dpr, dpr);
  ctx.drawImage(img, 0, 0, width, height);
  const blob = await new Promise<Blob | null>((r) => canvas.toBlob(r, 'image/png'));
  if (!blob) throw new Error('could not encode the screenshot');
  return { png: new Uint8Array(await blob.arrayBuffer()), width: canvas.width, height: canvas.height };
}
