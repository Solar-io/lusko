// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko

import { closeMainWindow, getPreferenceValues, showHUD } from "@raycast/api";
import { capture, summarize } from "./capture";

export default async function Command() {
  const { appId } = getPreferenceValues<Preferences>();
  try {
    // A no-view command leaves Raycast open: close it so the capture does not see it.
    await closeMainWindow();
    const result = await capture(appId, "full screen");
    await showHUD(summarize(result));
  } catch (e) {
    await showHUD(e instanceof Error ? e.message : String(e));
  }
}
