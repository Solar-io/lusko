// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko

import { closeMainWindow, getPreferenceValues, showHUD } from "@raycast/api";
import { startMeasuring } from "./lusko";

export default async function Command() {
  const { appId } = getPreferenceValues<Preferences>();
  try {
    // Close Raycast first, so Measure sees what you were looking at.
    await closeMainWindow();
    await startMeasuring(appId);
  } catch (e) {
    await showHUD(e instanceof Error ? e.message : String(e));
  }
}
