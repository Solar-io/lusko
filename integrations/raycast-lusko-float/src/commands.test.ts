// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Runs the real no-view command files with `@raycast/api` and `child_process`
// replaced, and records the order of what they do. Raycast leaves its window open
// for a no-view command, so anything that looks at the screen or at the app in
// front has to close it before asking Lusko.

import assert from "node:assert/strict";
import { registerHooks } from "node:module";
import { test } from "node:test";

const events: string[] = [];
(globalThis as unknown as { raycastEvents: string[] }).raycastEvents = events;

const data = (source: string) =>
  `data:text/javascript,${encodeURIComponent(source)}`;

const RAYCAST = data(`
  export const closeMainWindow = async () => globalThis.raycastEvents.push("close");
  export const showHUD = async () => globalThis.raycastEvents.push("hud");
  export const getPreferenceValues = () => ({ appId: "test.lusko" });
  export const LaunchProps = undefined;
`);

const CHILD = data(`
  export const execFile = (file, args, options, done) => {
    globalThis.raycastEvents.push("osascript");
    done(null, '{"id":"c","kind":"area","width":1,"height":1,"actions":[],"result":"unchanged","edits":0}', "");
  };
`);

registerHooks({
  resolve(specifier, context, next) {
    if (specifier === "@raycast/api")
      return { url: RAYCAST, shortCircuit: true };
    if (specifier === "node:child_process")
      return { url: CHILD, shortCircuit: true };
    // The command files import "./lusko" with no extension, as Raycast wants.
    if (/^\.\/(lusko|capture)$/.test(specifier))
      return next(`${specifier}.ts`, context);
    return next(specifier, context);
  },
});

for (const name of [
  "capture-area",
  "capture-fullscreen",
  "capture-window",
  "capture-last-area",
  "capture-scrolling",
  "capture-delayed",
  "measure",
  "writer-fix",
]) {
  test(`${name} closes Raycast before it asks Lusko`, async () => {
    events.length = 0;
    const command = (await import(`./${name}.ts`)).default;
    await command({ arguments: { mode: "area", seconds: "5" } });
    assert.deepEqual(events.slice(0, 2), ["close", "osascript"]);
  });
}
