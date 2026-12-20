// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko

import { getPreferenceValues, showHUD } from "@raycast/api";
import { showClipboard } from "./lusko";

export default async function Command() {
  const { appId } = getPreferenceValues<Preferences>();
  try {
    await showClipboard(appId);
  } catch (e) {
    await showHUD(e instanceof Error ? e.message : String(e));
  }
}
