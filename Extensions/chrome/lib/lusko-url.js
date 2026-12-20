// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Builds the `lusko://download` link. Pure: no chrome.* calls, so node:test can run it.
// Mirrors the app's rules (Sources/.../LuskoDLIntake.swift): http(s) only, no userinfo, no
// whitespace or control characters, 4096 byte cap. The app re-checks everything; this only
// avoids sending a link the app is certain to refuse.

(function (root, factory) {
  if (typeof module === "object" && module.exports) module.exports = factory();
  else root.LuskoURL = factory();
})(typeof self !== "undefined" ? self : this, function () {
  const MAX_URL_BYTES = 4096;
  const MAX_TITLE = 200;
  const TOKEN_RE = /^[0-9a-f]{64}$/;

  function utf8Length(s) {
    return new TextEncoder().encode(s).length;
  }

  /** The target as a normalised string, or null when Lusko would refuse it. */
  function cleanTarget(raw) {
    if (typeof raw !== "string") return null;
    const text = raw.trim();
    if (!text || utf8Length(text) > MAX_URL_BYTES) return null;
    if (/[\s\u0000-\u001f\u007f]/.test(text)) return null;
    let u;
    try { u = new URL(text); } catch (e) { return null; }
    if (u.protocol !== "http:" && u.protocol !== "https:") return null;
    if (!u.hostname || u.username || u.password) return null;
    return u.href;
  }

  function isValidToken(token) {
    return typeof token === "string" && TOKEN_RE.test(token);
  }

  /**
   * `lusko://download?url=…[&title=…][&token=…]`, or null.
   * A token that is not 64 lowercase hex characters is left out, so a mistyped one results in the
   * app's confirmation rather than a silently wrong link.
   */
  function buildDownloadURL({ url, title, token } = {}) {
    const target = cleanTarget(url);
    if (!target) return null;
    let link = "lusko://download?url=" + encodeURIComponent(target);
    if (typeof title === "string") {
      const t = title.replace(/[\u0000-\u001f\u007f]/g, " ").trim().slice(0, MAX_TITLE);
      if (t) link += "&title=" + encodeURIComponent(t);
    }
    if (isValidToken(token)) link += "&token=" + token;
    return link;
  }

  /**
   * Which URL a context-menu click means. Link beats media beats page, so right-clicking a link
   * on a video page sends the link.
   */
  function pickTarget(info, tab) {
    info = info || {};
    const order = [info.linkUrl, info.mediaType === "video" ? info.srcUrl : null, info.pageUrl, tab && tab.url];
    for (const candidate of order) {
      if (cleanTarget(candidate)) return candidate;
    }
    return null;
  }

  return { buildDownloadURL, cleanTarget, isValidToken, pickTarget, MAX_URL_BYTES };
});
