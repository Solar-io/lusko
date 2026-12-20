// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko

import { LaunchProps, getPreferenceValues, showHUD } from "@raycast/api";
import { downloadUrl } from "./lusko";

export default async function Command(
  props: LaunchProps<{ arguments: Arguments.Downloader }>,
) {
  const { appId } = getPreferenceValues<Preferences>();
  try {
    await downloadUrl(appId, props.arguments.url, props.arguments.format);
    await showHUD("Queued in Lusko's Downloader");
  } catch (e) {
    await showHUD(e instanceof Error ? e.message : String(e));
  }
}
