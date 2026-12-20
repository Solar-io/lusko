// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko

import { getPreferenceValues, showHUD } from "@raycast/api";
import { toggleFeature } from "./lusko";

export default async function ToggleMicMute() {
  const { appId } = getPreferenceValues<Preferences>();
  try {
    const state = await toggleFeature(appId, "micMute");
    await showHUD(state === "muted" ? "Microphone muted" : "Microphone unmuted");
  } catch (e) {
    await showHUD(e instanceof Error ? e.message : String(e));
  }
}
