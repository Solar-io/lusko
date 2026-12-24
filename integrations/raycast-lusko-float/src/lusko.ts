// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The only module that talks to Lusko. It builds AppleScript for Lusko's Float
// commands (Resources/Lusko.sdef in the app) and runs it with `osascript`. No
// Raycast imports here, so the pure parts can be tested with plain node.

import { execFile } from "node:child_process";

export interface Float {
  id: string;
  app: string;
  bundleID: string;
  title: string;
  /** "live", "frozen", "resolving", "offSpace", ... as Lusko reports it. */
  state: string;
  /** 0 when no auto-unpin timer is set. */
  autoUnpinMinutes: number;
  /** Present only while a timer is running. */
  minutesLeft?: number;
}

export interface PinnableWindow {
  windowID: number;
  app: string;
  bundleID: string;
  title: string;
  onScreen: boolean;
}

export interface PinOptions {
  windowID?: number;
  app?: string;
  title?: string;
  /** Release the float after this many minutes. */
  unpinAfter?: number;
}

/** The release build's bundle id. The Developer build is `cloud.noet.lusko.dev`. */
export const DEFAULT_APP_ID = "cloud.noet.lusko";

/** Escapes text for an AppleScript string literal. */
export function quote(text: string): string {
  return `"${text.replace(/\\/g, "\\\\").replace(/"/g, '\\"')}"`;
}

/** `tell application id "..." to <command>` */
export function tell(appId: string, command: string): string {
  const id = appId.trim() || DEFAULT_APP_ID;
  return `tell application id ${quote(id)} to ${command}`;
}

/** The `pin window` command. No options pins the frontmost window. */
export function pinCommand(options: PinOptions = {}): string {
  let command = "pin window";
  if (options.windowID !== undefined)
    command += ` window id ${Math.trunc(options.windowID)}`;
  if (options.app) command += ` app ${quote(options.app)}`;
  if (options.title) command += ` title ${quote(options.title)}`;
  if (options.unpinAfter !== undefined && options.unpinAfter > 0) {
    command += ` unpin after ${Math.trunc(options.unpinAfter)}`;
  }
  return command;
}

export function releaseCommand(id?: string): string {
  return id ? `release float ${quote(id)}` : "release float";
}

export const RELEASE_ALL_COMMAND = "release all floats";
export const LIST_FLOATS_COMMAND = "list floats";
export const LIST_WINDOWS_COMMAND = "list windows";

export function showCommand(id: string): string {
  return `show float ${quote(id)}`;
}

export const LIST_MODULES_COMMAND = "list modules";

/** A module Lusko can bring to the front (`list modules`). No URLs: only a name and a label. */
export interface LuskoModule {
  /** `<kind>/<id>`, such as `web/web.solve`. */
  address: string;
  kind: "web" | "tool" | "settings";
  id: string;
  title: string;
  /** SF Symbol name; informational only. */
  symbol: string;
}

/** `open module "<kind>/<id>"`. Only an address of the exact shape is ever built into a command. */
export function openModuleCommand(address: string): string {
  if (!/^(web|tool|settings)\/[A-Za-z0-9._-]{1,64}$/.test(address)) {
    throw new Error(`Not a module address: ${address}`);
  }
  return `open module ${quote(address)}`;
}

/** The only features `toggle feature` accepts. */
export type ToggleFeature = "keepAwake" | "micMute";

export function toggleCommand(feature: ToggleFeature): string {
  if (feature !== "keepAwake" && feature !== "micMute") {
    throw new Error(`Not a toggle: ${String(feature)}`);
  }
  return `toggle feature ${quote(feature)}`;
}

function parseArray<T>(json: string, what: string): T[] {
  let value: unknown;
  try {
    value = JSON.parse(json);
  } catch {
    throw new Error(`Lusko returned something that is not JSON for ${what}.`);
  }
  if (!Array.isArray(value))
    throw new Error(`Lusko returned no list for ${what}.`);
  return value as T[];
}

export function parseFloats(json: string): Float[] {
  return parseArray<Float>(json, "list floats");
}

export function parseWindows(json: string): PinnableWindow[] {
  return parseArray<PinnableWindow>(json, "list windows");
}

const TIMED_OUT = "Lusko did not answer in time.";

/**
 * What to show for an osascript failure. Lusko's own errors arrive as
 * "execution error: Lusko got an error: <sentence>. (1)"; the sentence is the
 * useful part. Anything else (Lusko not running, no Automation permission) is
 * passed through with the likely cause named.
 */
export function explainError(stderr: string): string {
  if (/-1712\b/.test(stderr)) return TIMED_OUT;
  const own = /got an error: (.*?)(?: \(\d+\))?\s*$/s.exec(stderr.trim());
  if (own) return own[1].trim();
  if (/-1743|not allowed to send Apple events|Not authorized/i.test(stderr)) {
    return "Raycast is not allowed to control Lusko. Allow it in System Settings > Privacy & Security > Automation.";
  }
  if (
    /-600|-1728|-10814|isn.t running|can.t find application|can.t get application/i.test(
      stderr,
    )
  ) {
    return "Lusko is not running, or the app id in this extension's preferences is wrong.";
  }
  return stderr.trim() || "osascript failed.";
}

/**
 * AppleScript gives up on an app after 2 minutes unless told otherwise, which is
 * shorter than a long capture delay or an area pick.
 */
export function withTimeout(script: string, timeoutMs: number): string {
  return `with timeout of ${Math.ceil(timeoutMs / 1000)} seconds\n${script}\nend timeout`;
}

/** How long osascript gets to report its own timeout before it is killed. */
const KILL_GRACE_MS = 5000;

/** Runs one AppleScript statement and returns its text result. */
export function runScript(
  script: string,
  timeoutMs = 15000,
  osascript = "/usr/bin/osascript",
): Promise<string> {
  return new Promise((resolve, reject) => {
    execFile(
      osascript,
      ["-e", withTimeout(script, timeoutMs)],
      { timeout: timeoutMs + KILL_GRACE_MS },
      (error, stdout, stderr) => {
        if (error) {
          // A killed child has no stderr, and error.message is the whole command line.
          const message = error.killed
            ? TIMED_OUT
            : explainError(String(stderr || error.message));
          reject(new Error(message));
          return;
        }
        resolve(String(stdout).trim());
      },
    );
  });
}

export async function listFloats(appId: string): Promise<Float[]> {
  return parseFloats(await runScript(tell(appId, LIST_FLOATS_COMMAND)));
}

export async function listWindows(appId: string): Promise<PinnableWindow[]> {
  return parseWindows(await runScript(tell(appId, LIST_WINDOWS_COMMAND)));
}

/** Resolves to the new float's id. */
export function pin(appId: string, options: PinOptions = {}): Promise<string> {
  return runScript(tell(appId, pinCommand(options)));
}

export function release(appId: string, id?: string): Promise<string> {
  return runScript(tell(appId, releaseCommand(id)));
}

export function releaseAll(appId: string): Promise<string> {
  return runScript(tell(appId, RELEASE_ALL_COMMAND));
}

export function show(appId: string, id: string): Promise<string> {
  return runScript(tell(appId, showCommand(id)));
}

export function parseModules(json: string): LuskoModule[] {
  return parseArray<LuskoModule>(json, "list modules").filter(
    (m) =>
      m !== null &&
      typeof m === "object" &&
      typeof m.address === "string" &&
      typeof m.title === "string",
  );
}

export async function listModules(appId: string): Promise<LuskoModule[]> {
  return parseModules(await runScript(tell(appId, LIST_MODULES_COMMAND)));
}

/** Resolves to the address that was opened. */
export function openModule(appId: string, address: string): Promise<string> {
  return runScript(tell(appId, openModuleCommand(address)));
}

/** Resolves to the requested state: on/off (keepAwake) or muted/unmuted (micMute). */
export function toggleFeature(
  appId: string,
  feature: ToggleFeature,
): Promise<string> {
  return runScript(tell(appId, toggleCommand(feature)));
}

export const START_MEASURING_COMMAND = "start measuring";
export const SHOW_CLIPBOARD_COMMAND = "show clipboard";

/** The audio formats a download may ask for. Anything else is the Downloader's saved default. */
export type DownloadFormat = "mp3" | "m4a" | "opus";

/**
 * Maps the Raycast dropdown / command to a format. undefined, "" and "default" mean the
 * Downloader's configured default (no format is sent). Any other value throws, so a typo never
 * silently downloads in the wrong format.
 */
export function downloadFormat(value?: string): DownloadFormat | undefined {
  const key = (value ?? "").trim().toLowerCase();
  if (key === "" || key === "default") return undefined;
  if (key === "mp3" || key === "m4a" || key === "opus") return key;
  throw new Error(`Unknown format "${key}". Use Default, MP3, M4A or Opus.`);
}

/** `download url "<url>" [format "mp3"]`. The app validates the link again; this only quotes it. */
export function downloadCommand(url: string, format?: string): string {
  const link = url.trim();
  if (!link) throw new Error("Paste a link to download.");
  const chosen = downloadFormat(format);
  return `download url ${quote(link)}${chosen ? ` format ${quote(chosen)}` : ""}`;
}

/** Resolves to the queued link. */
export function downloadUrl(
  appId: string,
  url: string,
  format?: string,
): Promise<string> {
  return runScript(tell(appId, downloadCommand(url, format)));
}

export function startMeasuring(appId: string): Promise<string> {
  return runScript(tell(appId, START_MEASURING_COMMAND));
}

export function showClipboard(appId: string): Promise<string> {
  return runScript(tell(appId, SHOW_CLIPBOARD_COMMAND));
}

// ---- Strike (WP-W): fix the text in front, pause, resume ---------------------------------
// The sdef verbs keep the `writer` names; every title a person sees says Strike.

export const WRITER_FIX_COMMAND = "writer fix";
export const WRITER_RESUME_COMMAND = "writer resume";
export const WRITER_STATUS_COMMAND = "writer status";

/** How long "Pause" pauses for, and the most Lusko will accept. */
export const WRITER_PAUSE_MINUTES = 60;
export const WRITER_PAUSE_MAX_MINUTES = 1440;

/** `writer pause <minutes>`. Minutes are a whole number from 1 to 1440; anything else is a mistake, not a default. */
export function writerPauseCommand(
  minutes: number = WRITER_PAUSE_MINUTES,
): string {
  if (
    !Number.isInteger(minutes) ||
    minutes < 1 ||
    minutes > WRITER_PAUSE_MAX_MINUTES
  ) {
    throw new Error(
      `Pause for 1 to ${WRITER_PAUSE_MAX_MINUTES} minutes, not ${String(minutes)}.`,
    );
  }
  return `writer pause ${minutes}`;
}

export interface WriterFixResult {
  result: "fixed" | "unchanged" | "held-back" | "could-not-review";
  /** "ax" or "paste"; absent when nothing was written. */
  method?: string;
  scope?: string;
  edits: number;
  /** `held-back` only: how many sentences have bigger changes to suggest. */
  sentences?: number;
  /** `could-not-review` only. */
  reason?: string;
}

function parseObject(json: string, what: string): Record<string, unknown> {
  let value: unknown;
  try {
    value = JSON.parse(json);
  } catch {
    throw new Error(`Lusko returned something that is not JSON for ${what}.`);
  }
  if (value === null || typeof value !== "object" || Array.isArray(value))
    throw new Error(`Lusko returned no object for ${what}.`);
  return value as Record<string, unknown>;
}

export function parseWriterFix(json: string): WriterFixResult {
  const o = parseObject(json, "writer fix");
  if (
    o.result !== "fixed" &&
    o.result !== "unchanged" &&
    o.result !== "held-back" &&
    o.result !== "could-not-review"
  )
    throw new Error(
      "Lusko sent an answer for writer fix that is not understood.",
    );
  const parsed: WriterFixResult = {
    result: o.result,
    method: typeof o.method === "string" ? o.method : undefined,
    scope: typeof o.scope === "string" ? o.scope : undefined,
    edits: typeof o.edits === "number" ? o.edits : 0,
  };
  if (typeof o.sentences === "number") parsed.sentences = o.sentences;
  if (typeof o.reason === "string") parsed.reason = o.reason;
  return parsed;
}

/** The line shown after a fix. Counts only: the text never comes back to Raycast. */
export function summarizeWriterFix(r: WriterFixResult): string {
  if (r.result === "unchanged") return "Strike: nothing to fix";
  if (r.result === "held-back") {
    const n = r.sentences ?? 0;
    return `Strike has bigger changes to suggest in ${n} sentence${n === 1 ? "" : "s"}. Turn on the preview to review them.`;
  }
  if (r.result === "could-not-review")
    return `Strike could not review this text${r.reason ? `: ${r.reason}` : ""}.`;
  return r.edits === 1
    ? "Strike: fixed 1 thing"
    : `Strike: fixed ${r.edits} things`;
}

export interface WriterStatus {
  paused: boolean;
  enabled: boolean;
  pausedUntil?: string;
}

export function parseWriterStatus(json: string): WriterStatus {
  const o = parseObject(json, "writer status");
  if (typeof o.paused !== "boolean")
    throw new Error("Lusko sent a Strike status that is not understood.");
  return {
    paused: o.paused,
    enabled: o.enabled !== false,
    pausedUntil: typeof o.pausedUntil === "string" ? o.pausedUntil : undefined,
  };
}

/** Lusko fixes whatever is in front when asked, so call this after Raycast has closed. */
export async function writerFix(appId: string): Promise<WriterFixResult> {
  return parseWriterFix(
    await runScript(tell(appId, WRITER_FIX_COMMAND), 20000),
  );
}

export async function writerStatus(appId: string): Promise<WriterStatus> {
  return parseWriterStatus(await runScript(tell(appId, WRITER_STATUS_COMMAND)));
}

/** Pauses Strike for an hour, or resumes it if it is paused. Resolves to what it is now. */
export async function toggleWriterPause(
  appId: string,
): Promise<"paused" | "resumed"> {
  const status = await writerStatus(appId);
  if (status.paused) {
    await runScript(tell(appId, WRITER_RESUME_COMMAND));
    return "resumed";
  }
  await runScript(tell(appId, writerPauseCommand()));
  return "paused";
}
