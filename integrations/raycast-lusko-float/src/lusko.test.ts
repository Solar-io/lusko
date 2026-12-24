// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Run with `npm test` (node's built-in runner; needs no Raycast). These cover
// the pure half of lusko.ts: the AppleScript it writes and how it reads replies.

import assert from "node:assert/strict";
import { test } from "node:test";
import {
  downloadCommand,
  downloadFormat,
  openModuleCommand,
  parseModules,
  toggleCommand,
  explainError,
  parseFloats,
  parseWindows,
  parseWriterFix,
  parseWriterStatus,
  pinCommand,
  runScript,
  withTimeout,
  quote,
  releaseCommand,
  showCommand,
  summarizeWriterFix,
  tell,
  writerPauseCommand,
} from "./lusko.ts";

test("quote escapes backslashes and quotes", () => {
  assert.equal(quote('He said "hi" \\ bye'), '"He said \\"hi\\" \\\\ bye"');
});

test("tell addresses the app by bundle id and falls back to the release id", () => {
  assert.equal(
    tell("cloud.noet.lusko.dev", "list floats"),
    'tell application id "cloud.noet.lusko.dev" to list floats',
  );
  assert.equal(
    tell("  ", "list floats"),
    'tell application id "cloud.noet.lusko" to list floats',
  );
});

test("pinCommand with no options pins the frontmost window", () => {
  assert.equal(pinCommand(), "pin window");
});

test("pinCommand names app, title, window id and timer", () => {
  assert.equal(
    pinCommand({ app: "Safari", title: 'A "quoted" tab', unpinAfter: 30 }),
    'pin window app "Safari" title "A \\"quoted\\" tab" unpin after 30',
  );
  assert.equal(pinCommand({ windowID: 4123.9 }), "pin window window id 4123");
  assert.equal(
    pinCommand({ app: "Safari", unpinAfter: 0 }),
    'pin window app "Safari"',
  );
});

test("release and show commands", () => {
  assert.equal(releaseCommand(), "release float");
  assert.equal(releaseCommand("f2"), 'release float "f2"');
  assert.equal(showCommand("f2"), 'show float "f2"');
});

test("parseFloats reads Lusko's list and rejects anything else", () => {
  const floats = parseFloats(
    '[{"app":"Safari","autoUnpinMinutes":30,"bundleID":"com.apple.Safari","id":"f1","minutesLeft":12,"state":"live","title":"Apple"}]',
  );
  assert.equal(floats.length, 1);
  assert.equal(floats[0].id, "f1");
  assert.equal(floats[0].minutesLeft, 12);
  assert.deepEqual(parseFloats("[]"), []);
  assert.throws(() => parseFloats("not json"), /not JSON/);
  assert.throws(() => parseFloats('{"id":"f1"}'), /no list/);
});

test("parseWindows reads the window list", () => {
  const windows = parseWindows(
    '[{"app":"Notes","bundleID":"com.apple.Notes","onScreen":true,"title":"","windowID":77}]',
  );
  assert.equal(windows[0].windowID, 77);
  assert.equal(windows[0].onScreen, true);
});

test("explainError extracts Lusko's own sentence", () => {
  assert.equal(
    explainError(
      "40:51: execution error: Lusko (Developer) got an error: No matching window. (1)\n",
    ),
    "No matching window.",
  );
});

test("explainError names the cause of the two common failures", () => {
  assert.match(
    explainError(
      "execution error: Not authorized to send Apple events to Lusko. (-1743)",
    ),
    /Automation/,
  );
  assert.match(
    explainError("execution error: Application isn’t running. (-600)"),
    /not running/,
  );
  assert.match(
    explainError('syntax error: Can’t get application id "x.y". (-1728)'),
    /not running, or the app id/,
  );
  assert.equal(explainError(""), "osascript failed.");
});

test("openModuleCommand builds only well-formed addresses", () => {
  assert.equal(
    openModuleCommand("web/web.solve"),
    'open module "web/web.solve"',
  );
  assert.equal(
    openModuleCommand("settings/webPortal"),
    'open module "settings/webPortal"',
  );
  for (const bad of [
    "",
    "web",
    "web/",
    "web/a/b",
    'web/a"; do shell script "x',
    "launch/x",
    "web/a b",
    `web/${"a".repeat(65)}`,
  ]) {
    assert.throws(() => openModuleCommand(bad), /Not a module address/, bad);
  }
});

test("toggleCommand accepts only the two allowed features", () => {
  assert.equal(toggleCommand("keepAwake"), 'toggle feature "keepAwake"');
  assert.equal(toggleCommand("micMute"), 'toggle feature "micMute"');
  assert.throws(
    // @ts-expect-error deliberately outside the type
    () => toggleCommand("brightness"),
    /Not a toggle/,
  );
});

test("parseModules reads Lusko's list, drops malformed rows, and rejects non-lists", () => {
  const rows = parseModules(
    '[{"address":"web/web.solve","kind":"web","id":"web.solve","title":"Solve","symbol":"function"},{"nope":1},null]',
  );
  assert.equal(rows.length, 1);
  assert.equal(rows[0].address, "web/web.solve");
  assert.throws(() => parseModules("{}"), /no list/);
  assert.throws(() => parseModules("nope"), /not JSON/);
});

test("downloadFormat: empty and Default mean the Downloader's own default", () => {
  assert.equal(downloadFormat(undefined), undefined);
  assert.equal(downloadFormat(""), undefined);
  assert.equal(downloadFormat("default"), undefined);
  assert.equal(downloadFormat("Default"), undefined);
});

test("downloadFormat: mp3, m4a and opus map; anything else throws", () => {
  assert.equal(downloadFormat("mp3"), "mp3");
  assert.equal(downloadFormat("MP3"), "mp3");
  assert.equal(downloadFormat("m4a"), "m4a");
  assert.equal(downloadFormat("opus"), "opus");
  assert.throws(() => downloadFormat("flac"), /Unknown format/);
  assert.throws(
    () => downloadFormat('mp3" & do shell script "x'),
    /Unknown format/,
  );
});

test("downloadCommand sends the format only when one was chosen, and quotes the link", () => {
  assert.equal(
    downloadCommand("https://a.example/v?x=1"),
    'download url "https://a.example/v?x=1"',
  );
  assert.equal(
    downloadCommand("https://a.example/v", "default"),
    'download url "https://a.example/v"',
  );
  assert.equal(
    downloadCommand(" https://a.example/v ", "mp3"),
    'download url "https://a.example/v" format "mp3"',
  );
  assert.equal(
    downloadCommand('https://a.example/"x'),
    'download url "https://a.example/\\"x"',
  );
  assert.throws(() => downloadCommand("   "), /Paste a link/);
});

test("writerPauseCommand sends whole minutes from 1 to 1440, an hour by default, and refuses anything else", () => {
  assert.equal(writerPauseCommand(), "writer pause 60");
  assert.equal(writerPauseCommand(1), "writer pause 1");
  assert.equal(writerPauseCommand(1440), "writer pause 1440");
  for (const bad of [0, -5, 1441, 1.5, Number.NaN, Number.POSITIVE_INFINITY])
    assert.throws(() => writerPauseCommand(bad), /Pause for 1 to 1440/);
});

test("the Strike fix reply is read for counts, and the HUD line says Strike and never carries text", () => {
  const fixed = parseWriterFix(
    '{"edits":2,"method":"ax","result":"fixed","scope":"selection"}',
  );
  assert.deepEqual(fixed, {
    result: "fixed",
    method: "ax",
    scope: "selection",
    edits: 2,
  });
  assert.equal(summarizeWriterFix(fixed), "Strike: fixed 2 things");
  assert.equal(
    summarizeWriterFix({ ...fixed, edits: 1 }),
    "Strike: fixed 1 thing",
  );
  const clean = parseWriterFix(
    '{"edits":0,"result":"unchanged","scope":"wholeField"}',
  );
  assert.equal(summarizeWriterFix(clean), "Strike: nothing to fix");
  assert.throws(() => parseWriterFix("not json"), /not JSON/);
  assert.throws(() => parseWriterFix("[1]"), /no object/);
  assert.throws(
    () => parseWriterFix('{"result":"exploded"}'),
    /not understood/,
  );
});

test("the Strike status reply needs a paused flag, and tolerates a missing enabled flag", () => {
  assert.deepEqual(
    parseWriterStatus(
      '{"paused":true,"enabled":true,"pausedUntil":"2026-10-25T20:00:00Z"}',
    ),
    { paused: true, enabled: true, pausedUntil: "2026-10-25T20:00:00Z" },
  );
  assert.deepEqual(parseWriterStatus('{"paused":false,"pausedUntil":null}'), {
    paused: false,
    enabled: true,
    pausedUntil: undefined,
  });
  assert.throws(() => parseWriterStatus('{"enabled":true}'), /not understood/);
});

test("osascript is told to wait as long as the caller does, not AppleScript's 2 minutes", async () => {
  assert.equal(
    withTimeout("x", 660000),
    "with timeout of 660 seconds\nx\nend timeout",
  );
  // /bin/echo stands in for osascript and prints what it was handed.
  assert.equal(
    await runScript("capture area", 660000, "/bin/echo"),
    "-e with timeout of 660 seconds\ncapture area\nend timeout",
  );
});

test("a timeout is a sentence, never the osascript command line", async () => {
  assert.equal(
    explainError(
      "execution error: Lusko got an error: AppleEvent timed out. (-1712)",
    ),
    "Lusko did not answer in time.",
  );
  // Real osascript, killed: `delay` outlasts the limit and the grace period.
  await assert.rejects(runScript("delay 30", 100), {
    message: "Lusko did not answer in time.",
  });
});

test("Strike's held-back and could-not-review replies are read, not called unknown", () => {
  assert.equal(
    summarizeWriterFix(parseWriterFix('{"result":"held-back","sentences":2}')),
    "Strike has bigger changes to suggest in 2 sentences. Turn on the preview to review them.",
  );
  assert.equal(
    summarizeWriterFix(
      parseWriterFix('{"reason":"length","result":"could-not-review"}'),
    ),
    "Strike could not review this text: length.",
  );
});
