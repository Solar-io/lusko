// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko

import { closeMainWindow, getPreferenceValues, showHUD } from "@raycast/api";
import { summarizeWriterFix, writerFix } from "./lusko";

// A no-view command leaves Raycast's window open, so this closes it; focus then takes a moment to return to the app
// that was in front. Strike fixes whatever is in front when it is asked, so it is asked after that moment.
const FOCUS_SETTLE_MS = 300;

export default async function Command() {
  const { appId } = getPreferenceValues<Preferences>();
  try {
    await closeMainWindow();
    await new Promise((resolve) => setTimeout(resolve, FOCUS_SETTLE_MS));
    await showHUD(summarizeWriterFix(await writerFix(appId)));
  } catch (e) {
    await showHUD(e instanceof Error ? e.message : String(e));
  }
}
