// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko

import { getPreferenceValues, showHUD } from "@raycast/api";
import { toggleWriterPause } from "./lusko";

export default async function Command() {
  const { appId } = getPreferenceValues<Preferences>();
  try {
    const now = await toggleWriterPause(appId);
    await showHUD(
      now === "paused" ? "Strike paused for an hour" : "Strike resumed",
    );
  } catch (e) {
    await showHUD(e instanceof Error ? e.message : String(e));
  }
}
