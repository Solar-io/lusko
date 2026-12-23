// Annotations on the screenshot: rectangles and arrows to point, solid black boxes to redact. Coordinates are in screenshot pixels so the marked copy is drawn at full resolution.

export type Tool = 'rect' | 'arrow' | 'redact';
export interface Shape { tool: Tool; x0: number; y0: number; x1: number; y1: number }

export const ANNOTATION_COLOR = '#ff2d87';
export const HALO_COLOR = 'rgba(0, 0, 0, 0.75)';

export class AnnotationStack {
  private list: Shape[] = [];
  get shapes(): readonly Shape[] { return this.list; }
  get count(): number { return this.list.length; }
  get canUndo(): boolean { return this.list.length > 0; }
  /** `minSize`: the smallest drag (either axis) that counts as a shape; a click is not one. Returns whether it was kept. */
  add(s: Shape, minSize = 6): boolean {
    if (Math.abs(s.x1 - s.x0) < minSize && Math.abs(s.y1 - s.y0) < minSize) return false;
    this.list.push({ ...s });
    return true;
  }
  undo(): Shape | undefined { return this.list.pop(); }
  clear(): void { this.list = []; }
}

export function arrowHead(x0: number, y0: number, x1: number, y1: number, size: number): [{ x: number; y: number }, { x: number; y: number }] {
  const a = Math.atan2(y1 - y0, x1 - x0);
  const spread = Math.PI / 7;
  return [
    { x: x1 - size * Math.cos(a - spread), y: y1 - size * Math.sin(a - spread) },
    { x: x1 - size * Math.cos(a + spread), y: y1 - size * Math.sin(a + spread) },
  ];
}

export interface Draw2D {
  strokeStyle: string | CanvasGradient | CanvasPattern;
  fillStyle: string | CanvasGradient | CanvasPattern;
  lineWidth: number;
  lineJoin: CanvasLineJoin;
  lineCap: CanvasLineCap;
  beginPath(): void;
  moveTo(x: number, y: number): void;
  lineTo(x: number, y: number): void;
  stroke(): void;
  rect(x: number, y: number, w: number, h: number): void;
  fillRect(x: number, y: number, w: number, h: number): void;
}

/** Redactions first (solid black, opaque), then the pointing marks over them. `unit` is the screenshot's pixel ratio. */
export function drawShapes(ctx: Draw2D, shapes: readonly Shape[], unit = 1): void {
  ctx.fillStyle = '#000';
  for (const s of shapes) {
    if (s.tool === 'redact') ctx.fillRect(Math.min(s.x0, s.x1), Math.min(s.y0, s.y1), Math.abs(s.x1 - s.x0), Math.abs(s.y1 - s.y0));
  }
  const marks = shapes.filter((s) => s.tool !== 'redact');
  const line = Math.max(3, 3 * unit);
  ctx.lineJoin = 'round';
  ctx.lineCap = 'round';
  for (const pass of [{ color: HALO_COLOR, width: line + 3 * unit }, { color: ANNOTATION_COLOR, width: line }] as const) {
    ctx.strokeStyle = pass.color;
    ctx.lineWidth = pass.width;
    for (const s of marks) {
      ctx.beginPath();
      if (s.tool === 'rect') {
        ctx.rect(Math.min(s.x0, s.x1), Math.min(s.y0, s.y1), Math.abs(s.x1 - s.x0), Math.abs(s.y1 - s.y0));
      } else {
        ctx.moveTo(s.x0, s.y0);
        ctx.lineTo(s.x1, s.y1);
        const [a, b] = arrowHead(s.x0, s.y0, s.x1, s.y1, Math.max(16, 14 * unit));
        ctx.moveTo(s.x1, s.y1);
        ctx.lineTo(a.x, a.y);
        ctx.moveTo(s.x1, s.y1);
        ctx.lineTo(b.x, b.y);
      }
      ctx.stroke();
    }
  }
}

/** Draws shapes onto the PNG and returns the new PNG. A browser implementation is `canvasRenderer`; tests pass a recorder. */
export type Renderer = (png: Uint8Array, shapes: readonly Shape[]) => Promise<Uint8Array>;

export const canvasRenderer: Renderer = async (png, shapes) => {
  const bmp = await createImageBitmap(new Blob([png as BlobPart], { type: 'image/png' }));
  const canvas = document.createElement('canvas');
  canvas.width = bmp.width;
  canvas.height = bmp.height;
  const ctx = canvas.getContext('2d');
  if (!ctx) throw new Error('no 2D canvas available');
  ctx.drawImage(bmp, 0, 0);
  drawShapes(ctx, shapes);
  const blob = await new Promise<Blob | null>((r) => canvas.toBlob(r, 'image/png'));
  if (!blob) throw new Error('could not encode the screenshot');
  return new Uint8Array(await blob.arrayBuffer());
};

/**
 * Turns the capture and the user's marks into the files that ship.
 * Redactions are burned into `screenshot` too: the plain capture must never carry something the user blacked out.
 */
export async function composeImages(png: Uint8Array, shapes: readonly Shape[], render: Renderer = canvasRenderer): Promise<{ screenshot: Uint8Array; annotated: Uint8Array | null }> {
  if (shapes.length === 0) return { screenshot: png, annotated: null };
  const redacts = shapes.filter((s) => s.tool === 'redact');
  return {
    screenshot: redacts.length ? await render(png, redacts) : png,
    annotated: await render(png, shapes),
  };
}
