// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko

import { getPreferenceValues, showHUD } from "@raycast/api";
import { releaseAll } from "./lusko";

export default async function ReleaseAll() {
  const { appId } = getPreferenceValues<Preferences>();
  try {
    const count = await releaseAll(appId);
    await showHUD(
      count === "1" ? "Released 1 float" : `Released ${count} floats`,
    );
  } catch (e) {
    await showHUD(e instanceof Error ? e.message : String(e));
  }
}
