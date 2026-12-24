// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Capture+ commands (WP-G G4). Builds AppleScript for the "Lusko Capture Suite" in
// Lusko's dictionary and runs it through lusko.ts, so there is still exactly one
// way this extension talks to Lusko: `osascript`, no port, no network, no URL
// scheme. No Raycast imports here, so the pure parts run under plain node.
//
// Nothing here works until Capture+ is installed and "Allow scripts and Raycast"
// is on in its settings; Lusko answers with a plain sentence when it is not, and
// `runScript` passes that sentence on.

import { quote, runScript, tell } from "./lusko.ts";

export type CaptureKind =
  "area" | "full screen" | "window" | "scrolling" | "last area";

/** Words Lusko accepts after `then`, in the order a caller wants them done. */
export type CaptureAction =
  "copy" | "save" | "edit" | "pin" | "thumbnail" | "send";

export interface CaptureOptions {
  /** Seconds to wait first. Lusko allows 0 to 300. */
  delay?: number;
  then?: CaptureAction[];
  /** The id of a destination, for `send`. */
  destination?: string;
  /** `window` only. */
  app?: string;
  title?: string;
  windowID?: number;
}

export interface Destination {
  id: string;
  label: string;
  kind: string;
  default: boolean;
  /** A folder destination's path. */
  path?: string;
  /** A MEGA destination's folder. */
  folder?: string;
  link?: boolean;
}

export interface RecentCapture {
  id: string;
  kind: string;
  created: string;
  width?: number;
  height?: number;
  path?: string;
}

/** What `capture ...` returns, as JSON text. */
export interface CaptureResult {
  id: string;
  kind: string;
  width: number;
  height: number;
  actions: string[];
  path?: string;
  link?: string;
  /** Why a scrolling capture ended early; absent after a clean finish. */
  note?: string;
}

/** A capture can wait on a person to pick an area, so the default 15 s is far too short. */
export const CAPTURE_TIMEOUT_MS = 11 * 60 * 1000;

export const LIST_DESTINATIONS_COMMAND = "list destinations";

/** The AppleScript statement for a capture, e.g. `capture window app "Safari" delay 3 then {"copy"}`. */
export function captureCommand(
  kind: CaptureKind,
  options: CaptureOptions = {},
): string {
  let command = `capture ${kind}`;
  if (options.windowID !== undefined)
    command += ` window id ${Math.trunc(options.windowID)}`;
  if (options.app) command += ` app ${quote(options.app)}`;
  if (options.title) command += ` title ${quote(options.title)}`;
  if (options.delay !== undefined && options.delay > 0)
    command += ` delay ${Math.trunc(options.delay)}`;
  if (options.then && options.then.length > 0)
    command += ` then {${options.then.map(quote).join(", ")}}`;
  if (options.destination)
    command += ` destination ${quote(options.destination)}`;
  return command;
}

export function sendLastCommand(destination?: string): string {
  return destination
    ? `send last capture destination ${quote(destination)}`
    : "send last capture";
}

export function listCapturesCommand(limit?: number): string {
  return limit !== undefined && limit > 0
    ? `list captures limit ${Math.trunc(limit)}`
    : "list captures";
}

/**
 * `open image`. A path opens that file; no path opens the clipboard image.
 * `inspector` opens the colour/ruler inspector instead of the editor.
 */
export function openImageCommand(path?: string, inspector = false): string {
  let command = path
    ? `open image ${quote(path)}`
    : "open image clipboard true";
  if (inspector) command += " inspector true";
  return command;
}

/**
 * The seconds argument of "Capture After Delay": a whole number from 1 to 300,
 * or an error sentence. Lusko checks again; this keeps a typo off osascript.
 */
export function parseDelay(text: string | undefined): number | string {
  const trimmed = (text ?? "").trim();
  if (!/^\d{1,3}$/.test(trimmed))
    return "Enter a whole number of seconds, 1 to 300.";
  const value = Number(trimmed);
  if (value < 1 || value > 300)
    return "Enter a whole number of seconds, 1 to 300.";
  return value;
}

function parseJSON<T>(json: string, what: string): T {
  try {
    return JSON.parse(json) as T;
  } catch {
    throw new Error(`Lusko returned something that is not JSON for ${what}.`);
  }
}

export function parseCaptureResult(json: string): CaptureResult {
  const value = parseJSON<CaptureResult>(json, "a capture");
  if (
    typeof value !== "object" ||
    value === null ||
    typeof value.id !== "string"
  )
    throw new Error("Lusko returned no capture.");
  return value;
}

export function parseDestinations(json: string): Destination[] {
  const value = parseJSON<unknown>(json, "list destinations");
  if (!Array.isArray(value))
    throw new Error("Lusko returned no list for list destinations.");
  return value as Destination[];
}

export function parseRecent(json: string): RecentCapture[] {
  const value = parseJSON<unknown>(json, "list captures");
  if (!Array.isArray(value))
    throw new Error("Lusko returned no list for list captures.");
  return value as RecentCapture[];
}

/** One line for a HUD. Never includes a link: a MEGA link carries its key. */
export function summarize(result: CaptureResult): string {
  const size = `${result.width} x ${result.height}`;
  const note = result.note ? `. ${result.note}` : "";
  return describeCapture(result, size) + note;
}

function describeCapture(result: CaptureResult, size: string): string {
  if (result.link) return `Captured ${size}, link in the result`;
  if (result.path)
    return `Captured ${size}, saved ${result.path.split("/").pop()}`;
  return `Captured ${size}`;
}

/** True for text that is safe to hand to the clipboard as a web link. */
export function isWebLink(text: string): boolean {
  return /^https:\/\/\S+$/.test(text);
}

export async function capture(
  appId: string,
  kind: CaptureKind,
  options: CaptureOptions = {},
): Promise<CaptureResult> {
  const text = await runScript(
    tell(appId, captureCommand(kind, options)),
    CAPTURE_TIMEOUT_MS,
  );
  return parseCaptureResult(text);
}

export async function listDestinations(appId: string): Promise<Destination[]> {
  return parseDestinations(
    await runScript(tell(appId, LIST_DESTINATIONS_COMMAND)),
  );
}

export async function listCaptures(
  appId: string,
  limit?: number,
): Promise<RecentCapture[]> {
  return parseRecent(await runScript(tell(appId, listCapturesCommand(limit))));
}

/** Resolves to a link when the destination made one, otherwise a path. */
export function sendLast(appId: string, destination?: string): Promise<string> {
  return runScript(
    tell(appId, sendLastCommand(destination)),
    CAPTURE_TIMEOUT_MS,
  );
}

export function openImage(
  appId: string,
  path?: string,
  inspector = false,
): Promise<string> {
  return runScript(tell(appId, openImageCommand(path, inspector)));
}
