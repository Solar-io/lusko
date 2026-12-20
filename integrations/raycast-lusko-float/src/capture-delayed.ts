// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko

import { LaunchProps, getPreferenceValues, showHUD } from "@raycast/api";
import { CaptureKind, capture, parseDelay, summarize } from "./capture";

const KINDS: Record<string, CaptureKind> = {
  area: "area",
  fullscreen: "full screen",
  window: "window",
};

export default async function CaptureDelayed(
  props: LaunchProps<{ arguments: Arguments.CaptureDelayed }>,
) {
  const { appId } = getPreferenceValues<Preferences>();
  const delay = parseDelay(props.arguments.seconds);
  if (typeof delay === "string") {
    await showHUD(delay);
    return;
  }
  const kind = KINDS[props.arguments.mode] ?? "full screen";
  try {
    const result = await capture(appId, kind, { delay });
    await showHUD(summarize(result));
  } catch (e) {
    await showHUD(e instanceof Error ? e.message : String(e));
  }
}
