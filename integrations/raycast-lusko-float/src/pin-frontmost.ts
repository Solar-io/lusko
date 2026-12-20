// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko

import { getPreferenceValues, showHUD } from "@raycast/api";
import { pin } from "./lusko";

export default async function PinFrontmost() {
  const { appId } = getPreferenceValues<Preferences>();
  try {
    // Raycast is not the frontmost app once its window closes, so this pins what you were using.
    await pin(appId);
    await showHUD("Floated the frontmost window");
  } catch (e) {
    await showHUD(e instanceof Error ? e.message : String(e));
  }
}
