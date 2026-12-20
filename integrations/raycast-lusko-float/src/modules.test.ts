// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Drift test: every module address the app can produce has a root-search command, and every
// command points at a real module. The app's side is read from the Swift sources (the same
// literals LuskoModules.allAddressable is built from), so adding a feature without a line in
// src/modules.json fails here. Pure: reads files, runs no Raycast and no Lusko.

import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { existsSync, readFileSync, readdirSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";
import { openModuleCommand } from "./lusko.ts";

// The extension compiles as commonjs for Raycast; node runs this file as ESM, where import.meta
// exists. tsc cannot see that, hence the suppression.
// @ts-expect-error TS1343: import.meta under module=commonjs
const ext = join(import.meta.dirname, "..");
const swiftRoot = join(ext, "../../Sources/Vorssaint/Lusko");

interface Entry {
  address: string;
  title: string;
  description: string;
}
const entries: Entry[] = JSON.parse(
  readFileSync(join(ext, "src/modules.json"), "utf8"),
);
const pkg = JSON.parse(readFileSync(join(ext, "package.json"), "utf8"));
const moduleCommands: { name: string; title: string; mode: string }[] =
  pkg.commands.filter((c: { name: string }) => c.name.startsWith("module-"));

function swiftFiles(dir: string): string[] {
  return readdirSync(dir, { withFileTypes: true }).flatMap((d) =>
    d.isDirectory()
      ? swiftFiles(join(dir, d.name))
      : d.name.endsWith(".swift")
        ? [join(dir, d.name)]
        : [],
  );
}

/** Ids a link may open only at their settings page (`LuskoOpenLink.userOnlyIDs`). */
function userOnlyIDs(): string[] {
  const text = readFileSync(
    join(swiftRoot, "Features/Launch/LuskoOpenLink.swift"),
    "utf8",
  );
  const set = text.match(/\buserOnlyIDs: Set<String> = \[([^\]]*)\]/);
  assert.ok(set, "LuskoOpenLink.userOnlyIDs not found");
  return [...set[1].matchAll(/"([A-Za-z0-9._-]+)"/g)].map((m) => m[1]);
}

/** Every address the app can list, derived from the Swift registry literals. */
function appAddresses(): Set<string> {
  const out = new Set<string>(["tool/scratchpad"]); // LuskoMenuBarTools.scratchpad
  for (const file of swiftFiles(swiftRoot)) {
    const text = readFileSync(file, "utf8");
    for (const m of text.matchAll(/\bpanelSectionID: "([A-Za-z0-9._-]+)"/g))
      out.add(`tool/${m[1]}`);
    for (const m of text.matchAll(/\bsettingsPageID: "([A-Za-z0-9._-]+)"/g))
      out.add(`settings/${m[1]}`);
    if (file.endsWith("LuskoWebSeed.swift"))
      for (const m of text.matchAll(/\bid: "(web\.[A-Za-z0-9._-]+)"/g))
        out.add(`web/${m[1]}`);
  }
  // A link refuses these outside settings, so a command for them could never work.
  for (const id of userOnlyIDs()) {
    out.delete(`tool/${id}`);
    out.delete(`web/${id}`);
  }
  return out;
}

test("the Swift scan found the registry (guards an inert scan)", () => {
  const app = appAddresses();
  assert.ok(app.size >= 20, `only ${app.size} addresses found`);
  for (const a of [
    "tool/measure",
    "settings/measure",
    "tool/scratchpad",
    "settings/flash",
    "tool/folderRules",
  ])
    assert.ok(app.has(a), `scan missed ${a}`);
});

test("no command opens a user-only module outside its settings page", () => {
  const ids = userOnlyIDs();
  assert.ok(ids.includes("dictation") && ids.includes("otp"), `read ${ids}`);
  const refused = entries
    .map((e) => e.address)
    .filter((a) => !a.startsWith("settings/") && ids.includes(a.split("/")[1]));
  assert.deepEqual(refused, [], `commands a link refuses: ${refused.join(", ")}`);
});

test("every module address the app can produce has a command", () => {
  const have = new Set(entries.map((e) => e.address));
  const missing = [...appAddresses()].filter((a) => !have.has(a));
  assert.deepEqual(missing, [], `no command for: ${missing.join(", ")}`);
});

test("every command points at a module the app can produce", () => {
  const app = appAddresses();
  const dangling = entries.map((e) => e.address).filter((a) => !app.has(a));
  assert.deepEqual(
    dangling,
    [],
    `command for no module: ${dangling.join(", ")}`,
  );
});

test("modules.json has no duplicate address or title, and every address is openable", () => {
  assert.equal(new Set(entries.map((e) => e.address)).size, entries.length);
  assert.equal(new Set(entries.map((e) => e.title)).size, entries.length);
  for (const e of entries) {
    assert.ok(
      e.title && e.description,
      `${e.address} needs title and description`,
    );
    assert.equal(openModuleCommand(e.address), `open module "${e.address}"`);
  }
});

test("package.json carries exactly one no-view command per entry, titles unique across the extension", () => {
  assert.equal(moduleCommands.length, entries.length);
  const byTitle = new Map(moduleCommands.map((c) => [c.title, c]));
  for (const e of entries) {
    const c = byTitle.get(e.title);
    assert.ok(c, `package.json has no command titled ${e.title}`);
    assert.equal(c.mode, "no-view");
  }
  const all: string[] = pkg.commands.map((c: { title: string }) => c.title);
  assert.equal(new Set(all).size, all.length, "two commands share a title");
});

test("each generated command file opens exactly its own address", () => {
  for (const c of moduleCommands) {
    const file = join(ext, "src", `${c.name}.ts`);
    assert.ok(existsSync(file), `${c.name}.ts is missing`);
    const addr = [
      ...readFileSync(file, "utf8").matchAll(/openAddress\("([^"]+)"\)/g),
    ];
    assert.equal(addr.length, 1, `${c.name}.ts must call openAddress once`);
    const entry = entries.find((e) => e.title === c.title);
    assert.equal(
      addr[0][1],
      entry?.address,
      `${c.name}.ts opens the wrong module`,
    );
  }
});

test("generated files are current (generate-modules --check)", () => {
  execFileSync(
    process.execPath,
    [join(ext, "scripts/generate-modules.mjs"), "--check"],
    {
      stdio: "pipe",
    },
  );
});

// The root-search commands solar.io types by name. Each is a hand-written command (not a module-*
// entry) whose AppleScript verb must exist in the app's dictionary, so renaming a verb in the
// sdef without updating the extension fails here.
const rootCommands: { title: string; name: string; verb?: string }[] = [
  { title: "Downloader", name: "downloader", verb: "download url" },
  { title: "Downloader MP3", name: "downloader-mp3", verb: "download url" },
  { title: "Measure", name: "measure", verb: "start measuring" },
  { title: "Strike: Fix Text", name: "writer-fix", verb: "writer fix" },
  { title: "Strike: Pause/Resume", name: "writer-pause", verb: "writer pause" },
  { title: "Clipboard (Lusko)", name: "clipboard", verb: "show clipboard" },
  { title: "Portal", name: "portal" },
];

test("root commands exist, are unique, have a source file, and their sdef verb exists", () => {
  const sdef = readFileSync(join(ext, "../../Resources/Lusko.sdef"), "utf8");
  for (const r of rootCommands) {
    const cmds = pkg.commands.filter(
      (c: { title: string }) => c.title === r.title,
    );
    assert.equal(cmds.length, 1, `exactly one command titled ${r.title}`);
    assert.equal(cmds[0].name, r.name);
    assert.ok(
      existsSync(join(ext, "src", `${r.name}.ts`)) ||
        existsSync(join(ext, "src", `${r.name}.tsx`)),
      `${r.name} has no source file`,
    );
    if (r.verb)
      assert.ok(
        sdef.includes(`<command name="${r.verb}"`),
        `Lusko.sdef has no "${r.verb}"`,
      );
  }
});

test("Strike's Raycast commands send only AppleScript verbs the sdef declares, and none is a URL (they change state)", () => {
  const sdef = readFileSync(join(ext, "../../Resources/Lusko.sdef"), "utf8");
  const luskoTs = readFileSync(join(ext, "src/lusko.ts"), "utf8");
  for (const verb of [
    "writer fix",
    "writer pause",
    "writer resume",
    "writer status",
  ]) {
    assert.ok(sdef.includes(`<command name="${verb}"`), `sdef lacks ${verb}`);
    assert.ok(luskoTs.includes(verb), `lusko.ts never sends ${verb}`);
  }
  for (const file of ["writer-fix.ts", "writer-pause.ts"]) {
    const text = readFileSync(join(ext, "src", file), "utf8");
    assert.ok(
      !/open-address|openAddress|mixer:\/\//.test(text),
      `${file} must not use a URL`,
    );
  }
  assert.ok(sdef.includes('name="Lusko Strike Suite"'));
  assert.ok(sdef.includes('<command name="writer check text"'));
});

test("Downloader arguments: required url, optional format dropdown Default/MP3/M4A/Opus; MP3 has only url", () => {
  const byName = (n: string) =>
    pkg.commands.find((c: { name: string }) => c.name === n);
  const d = byName("downloader").arguments;
  assert.deepEqual(
    d.map((a: { name: string; required: boolean; type: string }) => [
      a.name,
      a.type,
      a.required,
    ]),
    [
      ["url", "text", true],
      ["format", "dropdown", false],
    ],
  );
  assert.deepEqual(
    d[1].data.map((x: { value: string }) => x.value),
    ["default", "mp3", "m4a", "opus"],
  );
  const m = byName("downloader-mp3").arguments;
  assert.deepEqual(
    m.map((a: { name: string }) => a.name),
    ["url"],
  );
});

test("no user-visible title still says Rules, and every Capture command has the Capture+ form", () => {
  const titles: string[] = pkg.commands.map((c: { title: string }) => c.title);
  assert.deepEqual(
    titles.filter((t) => /rules/i.test(t)),
    [],
  );
  assert.ok(titles.includes("Filer") && titles.includes("Filer Settings"));
  assert.deepEqual(
    titles.filter((t) => /^capture(?!\+)/i.test(t)),
    [],
  );
  for (const t of [
    "Capture+ Area",
    "Capture+ Full Screen",
    "Capture+ Window",
    "Capture+ Last Area Again",
    "Capture+ Scrolling",
    "Capture+ After Delay",
    "Capture+ Send Last",
    "Capture+ Recent",
    "Capture+ Settings",
  ])
    assert.ok(titles.includes(t), `missing ${t}`);
});
