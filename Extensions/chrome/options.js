// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The token lives in chrome.storage.local (this browser profile only; never synced).

const field = document.getElementById("token");
const status = document.getElementById("status");

function say(text) { status.textContent = text; }

chrome.storage.local.get("token").then(({ token }) => {
  if (token) field.value = token;
});

document.getElementById("save").addEventListener("click", async () => {
  const value = field.value.trim().toLowerCase();
  if (!LuskoURL.isValidToken(value)) {
    say("That is not a Lusko token (64 characters, 0-9 and a-f).");
    return;
  }
  await chrome.storage.local.set({ token: value });
  field.value = value;
  say("Saved. Downloads from this browser skip Lusko's confirmation.");
});

document.getElementById("clear").addEventListener("click", async () => {
  await chrome.storage.local.remove("token");
  field.value = "";
  say("Cleared. Lusko will ask before each download.");
});
