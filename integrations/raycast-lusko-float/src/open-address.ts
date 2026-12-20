// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko

import { getPreferenceValues, showHUD } from "@raycast/api";
import { openModule } from "./lusko";

/** Body of every generated `module-*` command: open one module by address. */
export async function openAddress(address: string): Promise<void> {
  const { appId } = getPreferenceValues<Preferences>();
  try {
    await openModule(appId, address);
  } catch (e) {
    await showHUD(e instanceof Error ? e.message : String(e));
  }
}
