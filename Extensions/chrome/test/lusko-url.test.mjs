// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
import test from "node:test";
import assert from "node:assert/strict";
import { createRequire } from "node:module";

const { buildDownloadURL, cleanTarget, isValidToken, pickTarget } =
  createRequire(import.meta.url)("../lib/lusko-url.js");

const TOKEN = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";

test("builds a percent-encoded link with title and token", () => {
  const link = buildDownloadURL({ url: "https://www.youtube.com/watch?v=jNQXAC9IVRw", title: "Me at the zoo", token: TOKEN });
  assert.equal(link,
    "lusko://download?url=https%3A%2F%2Fwww.youtube.com%2Fwatch%3Fv%3DjNQXAC9IVRw&title=Me%20at%20the%20zoo&token=" + TOKEN);
});

test("the link round-trips through URL parsing to the exact target", () => {
  const target = "https://example.org/a%20b?x=1&y=2#frag";
  const link = buildDownloadURL({ url: target });
  const back = new URL(link).searchParams.getAll("url");
  assert.deepEqual(back, ["https://example.org/a%20b?x=1&y=2#frag"]);
});

test("refuses everything that is not a plain http(s) link", () => {
  for (const bad of ["file:///etc/passwd", "javascript:alert(1)", "data:text/html,x", "chrome://settings",
    "ftp://a.example/x", "--exec=rm", "", "   ", null, undefined, 42, "http://u@evil.example/",
    "http://u:p@evil.example/", "https://a.example/\nx", "https://a.example/\u0000"]) {
    assert.equal(buildDownloadURL({ url: bad }), null, `refused: ${JSON.stringify(bad)}`);
  }
});

test("refuses a target over 4096 bytes", () => {
  assert.equal(buildDownloadURL({ url: "https://a.example/" + "a".repeat(4100) }), null);
  assert.notEqual(buildDownloadURL({ url: "https://a.example/" + "a".repeat(4000) }), null);
});

test("a malformed token is left out, never sent", () => {
  for (const bad of ["abc", TOKEN.toUpperCase(), TOKEN + "0", "", null, undefined, TOKEN.slice(1) + "g"]) {
    assert.ok(!buildDownloadURL({ url: "https://a.example/", token: bad }).includes("token="), `dropped: ${bad}`);
  }
  assert.ok(isValidToken(TOKEN));
  assert.ok(!isValidToken("x"));
});

test("title control characters become spaces and the title is capped", () => {
  const link = buildDownloadURL({ url: "https://a.example/", title: "a\nb\u0000c" });
  assert.ok(link.includes("&title=a%20b%20c"), link);
  const long = buildDownloadURL({ url: "https://a.example/", title: "x".repeat(500) });
  assert.equal(new URL(long).searchParams.get("title").length, 200);
  assert.ok(!buildDownloadURL({ url: "https://a.example/", title: "   " }).includes("title="));
});

test("context menu: link beats video beats page", () => {
  const tab = { url: "https://tab.example/" };
  assert.equal(pickTarget({ linkUrl: "https://l.example/", srcUrl: "https://v.example/", mediaType: "video", pageUrl: "https://p.example/" }, tab), "https://l.example/");
  assert.equal(pickTarget({ srcUrl: "https://v.example/x.mp4", mediaType: "video", pageUrl: "https://p.example/" }, tab), "https://v.example/x.mp4");
  assert.equal(pickTarget({ srcUrl: "blob:https://p.example/uuid", mediaType: "video", pageUrl: "https://p.example/" }, tab), "https://p.example/");
  assert.equal(pickTarget({ linkUrl: "javascript:void(0)", pageUrl: "https://p.example/" }, tab), "https://p.example/");
  assert.equal(pickTarget({}, tab), "https://tab.example/");
  assert.equal(pickTarget({ pageUrl: "chrome://newtab" }, { url: "chrome://newtab" }), null);
});

test("cleanTarget normalises", () => {
  assert.equal(cleanTarget("  HTTPS://Example.ORG/a  "), "https://example.org/a");
});
