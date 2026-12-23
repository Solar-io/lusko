/**
 * The app's height on a phone while the system keyboard is up (build plan
 * 1.6). Mobile browsers leave the layout viewport (and `100dvh`) at full
 * height and shrink only the visual viewport, so without this the bottom of
 * the app (the token strip, the sheet list's footer) sits behind the keyboard.
 *
 * Returns the height to write as `--app-height`, or null when the keyboard is
 * down and `100dvh` is right. A keyboard is taller than any browser toolbar,
 * so a gap under KEYBOARD_MIN_PX is not one. Rounded down so the app never
 * overflows the visible area by a fraction of a pixel.
 */
export const KEYBOARD_MIN_PX = 120

export function keyboardAppHeight(layoutHeight: number, visualHeight: number): string | null {
  if (!Number.isFinite(layoutHeight) || !Number.isFinite(visualHeight) || visualHeight <= 0) return null
  if (layoutHeight - visualHeight < KEYBOARD_MIN_PX) return null
  return `${Math.floor(visualHeight)}px`
}
