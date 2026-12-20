// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko

import {
  Action,
  ActionPanel,
  Clipboard,
  Icon,
  List,
  Toast,
  getPreferenceValues,
  showHUD,
  showToast,
} from "@raycast/api";
import { useEffect, useState } from "react";
import { Destination, isWebLink, listDestinations, sendLast } from "./capture";

export default function SendLastCapture() {
  const { appId } = getPreferenceValues<Preferences>();
  const [destinations, setDestinations] = useState<Destination[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | undefined>();

  useEffect(() => {
    listDestinations(appId)
      .then(setDestinations)
      .catch((e) => setError(e instanceof Error ? e.message : String(e)))
      .finally(() => setLoading(false));
  }, [appId]);

  async function send(destination: Destination) {
    await showToast({
      style: Toast.Style.Animated,
      title: `Sending to ${destination.label}`,
    });
    try {
      // Lusko asks on screen before a MEGA destination makes its first link.
      const result = await sendLast(appId, destination.id);
      if (isWebLink(result)) {
        // The link carries its key: it goes to the clipboard, never into a toast.
        await Clipboard.copy(result);
        await showHUD("Link copied");
      } else {
        await showHUD(result ? `Sent to ${result}` : "Sent");
      }
    } catch (e) {
      await showToast({
        style: Toast.Style.Failure,
        title: "Lusko",
        message: e instanceof Error ? e.message : String(e),
      });
    }
  }

  return (
    <List isLoading={loading} searchBarPlaceholder="Send the last capture to">
      {error ? (
        <List.EmptyView
          icon={Icon.ExclamationMark}
          title="Lusko"
          description={error}
        />
      ) : (
        destinations.map((d) => (
          <List.Item
            key={d.id}
            title={d.label}
            subtitle={d.path ?? d.folder ?? ""}
            accessories={d.default ? [{ text: "Default" }] : []}
            icon={d.kind === "mega" ? Icon.Cloud : Icon.Folder}
            actions={
              <ActionPanel>
                <Action title="Send Last Capture" onAction={() => send(d)} />
              </ActionPanel>
            }
          />
        ))
      )}
    </List>
  );
}
