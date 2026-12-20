// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko

import { LaunchProps, getPreferenceValues, showHUD } from "@raycast/api";
import { openImage } from "./capture";

/** A path argument opens that file; leaving it empty opens the clipboard image. */
export default async function OpenImage(
  props: LaunchProps<{ arguments: Arguments.OpenImage }>,
) {
  const { appId } = getPreferenceValues<Preferences>();
  const path = (props.arguments.path ?? "").trim();
  try {
    const opened = await openImage(appId, path || undefined);
    await showHUD(
      opened === "clipboard"
        ? "Opened the clipboard image"
        : "Opened the image",
    );
  } catch (e) {
    await showHUD(e instanceof Error ? e.message : String(e));
  }
}
