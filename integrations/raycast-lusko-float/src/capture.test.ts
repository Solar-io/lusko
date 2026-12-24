// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Run with `npm test` (node's built-in runner; needs no Raycast). The pure half of
// capture.ts: the AppleScript it writes and how it reads Lusko's replies. Every
// expected string is written out by hand.

import assert from "node:assert/strict";
import { test } from "node:test";
import {
  CAPTURE_TIMEOUT_MS,
  captureCommand,
  isWebLink,
  listCapturesCommand,
  openImageCommand,
  parseCaptureResult,
  parseDelay,
  parseDestinations,
  parseRecent,
  sendLastCommand,
  summarize,
} from "./capture.ts";

test("captureCommand with no options is the bare command", () => {
  assert.equal(captureCommand("area"), "capture area");
  assert.equal(captureCommand("full screen"), "capture full screen");
  assert.equal(captureCommand("last area"), "capture last area");
  assert.equal(captureCommand("scrolling"), "capture scrolling");
});

test("captureCommand writes delay, then in order, and destination", () => {
  assert.equal(
    captureCommand("full screen", {
      delay: 7,
      then: ["save", "copy", "send"],
      destination: "local-1",
    }),
    'capture full screen delay 7 then {"save", "copy", "send"} destination "local-1"',
  );
});

test("captureCommand leaves out a zero delay and an empty list", () => {
  assert.equal(captureCommand("area", { delay: 0, then: [] }), "capture area");
});

test("captureCommand names a window by id, or by app and title, escaping quotes", () => {
  assert.equal(
    captureCommand("window", { windowID: 4123.9 }),
    "capture window window id 4123",
  );
  assert.equal(
    captureCommand("window", { app: "Safari", title: 'A "quoted" tab' }),
    'capture window app "Safari" title "A \\"quoted\\" tab"',
  );
});

test("a destination id with a quote cannot break out of the script", () => {
  assert.equal(
    sendLastCommand('x" & (do shell script "id") & "'),
    'send last capture destination "x\\" & (do shell script \\"id\\") & \\""',
  );
});

test("a destination id in a capture cannot break out of the script either", () => {
  assert.equal(
    captureCommand("area", { then: ["send"], destination: 'a" & "b' }),
    'capture area then {"send"} destination "a\\" & \\"b"',
  );
});

test("a capture may wait on a person, so its timeout is 11 minutes", () => {
  assert.equal(CAPTURE_TIMEOUT_MS, 660000);
});

test("send, list and open commands", () => {
  assert.equal(sendLastCommand(), "send last capture");
  assert.equal(
    sendLastCommand("mega-1"),
    'send last capture destination "mega-1"',
  );
  assert.equal(listCapturesCommand(), "list captures");
  assert.equal(listCapturesCommand(25.7), "list captures limit 25");
  assert.equal(listCapturesCommand(0), "list captures");
  assert.equal(openImageCommand(), "open image clipboard true");
  assert.equal(openImageCommand("/tmp/a b.png"), 'open image "/tmp/a b.png"');
  assert.equal(
    openImageCommand("/tmp/a.png", true),
    'open image "/tmp/a.png" inspector true',
  );
});

test("parseDelay takes whole seconds from 1 to 300 only", () => {
  assert.equal(parseDelay("1"), 1);
  assert.equal(parseDelay(" 30 "), 30);
  assert.equal(parseDelay("300"), 300);
  for (const bad of [
    "0",
    "301",
    "-5",
    "2.5",
    "ten",
    "",
    undefined,
    "1e2",
    "0007x",
  ]) {
    assert.equal(
      parseDelay(bad),
      "Enter a whole number of seconds, 1 to 300.",
      `rejects ${String(bad)}`,
    );
  }
});

test("parseCaptureResult reads Lusko's JSON and rejects anything else", () => {
  const result = parseCaptureResult(
    '{"actions":["copy"],"height":600,"id":"abc","kind":"area","path":"/tmp/a.png","width":800}',
  );
  assert.equal(result.id, "abc");
  assert.equal(result.width, 800);
  assert.equal(result.path, "/tmp/a.png");
  assert.throws(() => parseCaptureResult("not json"), /not JSON/);
  assert.throws(() => parseCaptureResult("[]"), /no capture/);
  assert.throws(() => parseCaptureResult("null"), /no capture/);
});

test("parseDestinations and parseRecent read lists", () => {
  const destinations = parseDestinations(
    '[{"default":true,"id":"local-1","kind":"local","label":"Shots","path":"/s"}]',
  );
  assert.equal(destinations[0].id, "local-1");
  assert.equal(destinations[0].default, true);
  assert.deepEqual(parseDestinations("[]"), []);
  assert.throws(() => parseDestinations('{"id":1}'), /no list/);
  const recent = parseRecent(
    '[{"created":"2023-11-14T22:13:20Z","height":50,"id":"x","kind":"screenshot","width":100}]',
  );
  assert.equal(recent[0].width, 100);
  assert.throws(() => parseRecent("nope"), /not JSON/);
});

test("summarize never puts a link in the line", () => {
  const base = { id: "i", kind: "area", width: 800, height: 600, actions: [] };
  assert.equal(summarize(base), "Captured 800 x 600");
  assert.equal(
    summarize({ ...base, path: "/Users/s/Desktop/Shot 1.png" }),
    "Captured 800 x 600, saved Shot 1.png",
  );
  const withLink = summarize({
    ...base,
    link: "https://mega.nz/file/AbC#SECRETKEY",
  });
  assert.equal(withLink, "Captured 800 x 600, link in the result");
  assert.ok(!withLink.includes("SECRETKEY"));
});

test("isWebLink accepts https links only", () => {
  assert.equal(isWebLink("https://mega.nz/file/AbC#key"), true);
  assert.equal(isWebLink("http://example.com"), false);
  assert.equal(isWebLink("mega:/Lusko/Screenshots"), false);
  assert.equal(isWebLink("/Users/s/a.png"), false);
  assert.equal(isWebLink("https://a b"), false);
});

test("summarize says why a scrolling capture ended early", () => {
  const result = parseCaptureResult(
    '{"actions":[],"height":9000,"id":"s","kind":"scrolling","note":"The height limit was reached","width":800}',
  );
  assert.equal(
    summarize(result),
    "Captured 800 x 9000. The height limit was reached",
  );
});
