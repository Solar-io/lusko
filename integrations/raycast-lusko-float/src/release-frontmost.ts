// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko

import { getPreferenceValues, showHUD } from "@raycast/api";
import { release } from "./lusko";

export default async function ReleaseFrontmost() {
  const { appId } = getPreferenceValues<Preferences>();
  try {
    await release(appId);
    await showHUD("Released the float");
  } catch (e) {
    await showHUD(e instanceof Error ? e.message : String(e));
  }
}
