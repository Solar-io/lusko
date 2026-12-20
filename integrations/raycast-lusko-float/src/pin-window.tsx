// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko

import {
  Action,
  ActionPanel,
  Icon,
  List,
  Toast,
  closeMainWindow,
  getPreferenceValues,
  showToast,
} from "@raycast/api";
import { useEffect, useState } from "react";
import { PinnableWindow, listWindows, pin } from "./lusko";

export default function PinWindow() {
  const { appId } = getPreferenceValues<Preferences>();
  const [windows, setWindows] = useState<PinnableWindow[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | undefined>();

  useEffect(() => {
    listWindows(appId)
      .then(setWindows)
      .catch((e) => setError(e instanceof Error ? e.message : String(e)))
      .finally(() => setLoading(false));
  }, [appId]);

  async function pinWindow(window: PinnableWindow, unpinAfter?: number) {
    try {
      // The window id is exact; app and title would be a guess when two windows share a title.
      await pin(appId, { windowID: window.windowID, unpinAfter });
      await closeMainWindow();
      await showToast({
        style: Toast.Style.Success,
        title: "Floated",
        message: window.title || window.app,
      });
    } catch (e) {
      await showToast({
        style: Toast.Style.Failure,
        title: "Lusko",
        message: e instanceof Error ? e.message : String(e),
      });
    }
  }

  return (
    <List isLoading={loading} searchBarPlaceholder="Search windows to float">
      {error ? (
        <List.EmptyView
          icon={Icon.ExclamationMark}
          title="Could not list windows"
          description={error}
        />
      ) : (
        <List.EmptyView icon={Icon.Window} title="No windows" />
      )}
      {windows.map((w) => (
        <List.Item
          key={w.windowID}
          icon={Icon.Window}
          title={w.title || w.app}
          subtitle={w.title ? w.app : undefined}
          accessories={w.onScreen ? [] : [{ text: "other Space" }]}
          keywords={[w.app, w.bundleID]}
          actions={
            <ActionPanel>
              <Action
                title="Float Window"
                icon={Icon.Pin}
                onAction={() => pinWindow(w)}
              />
              <Action
                title="Float for 15 Minutes"
                icon={Icon.Clock}
                onAction={() => pinWindow(w, 15)}
              />
              <Action
                title="Float for 30 Minutes"
                icon={Icon.Clock}
                onAction={() => pinWindow(w, 30)}
              />
              <Action
                title="Float for 60 Minutes"
                icon={Icon.Clock}
                onAction={() => pinWindow(w, 60)}
              />
            </ActionPanel>
          }
        />
      ))}
    </List>
  );
}
