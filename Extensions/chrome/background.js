// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Toolbar button and context menu. Both end in `sendToLusko`, which navigates the CURRENT tab to
// `lusko://download?...`. Chrome hands a custom scheme to the OS without replacing the page, so no
// extra tab appears. The first time, Chrome asks whether this site may open Lusko; tick "always".

importScripts("lib/lusko-url.js");

const MENU_ID = "lusko-download";

chrome.runtime.onInstalled.addListener(() => {
  chrome.contextMenus.create({
    id: MENU_ID,
    title: "Download with Lusko",
    contexts: ["link", "video", "page"],
  });
});

async function getToken() {
  const { token } = await chrome.storage.local.get("token");
  return token;
}

async function sendToLusko(target, title, tabId) {
  const link = LuskoURL.buildDownloadURL({ url: target, title, token: await getToken() });
  if (!link) {
    await flashBadge("!", "#c0392b");
    return false;
  }
  if (typeof tabId === "number") {
    await chrome.tabs.update(tabId, { url: link });
  } else {
    // No tab to navigate (rare): open one in the background and close it again.
    const tab = await chrome.tabs.create({ url: link, active: false });
    setTimeout(() => chrome.tabs.remove(tab.id).catch(() => {}), 1500);
  }
  await flashBadge("OK", "#2e7d32");
  return true;
}

async function flashBadge(text, color) {
  await chrome.action.setBadgeBackgroundColor({ color });
  await chrome.action.setBadgeText({ text });
  setTimeout(() => chrome.action.setBadgeText({ text: "" }), 1500);
}

chrome.action.onClicked.addListener((tab) => {
  sendToLusko(tab.url, tab.title, tab.id);
});

chrome.contextMenus.onClicked.addListener((info, tab) => {
  if (info.menuItemId !== MENU_ID) return;
  const target = LuskoURL.pickTarget(info, tab);
  // The page title only describes the page; for a link it would mislead, so leave it out.
  const title = target === info.pageUrl || target === (tab && tab.url) ? tab && tab.title : undefined;
  sendToLusko(target, title, tab && tab.id);
});
