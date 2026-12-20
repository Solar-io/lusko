// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko

import {
  Action,
  ActionPanel,
  Icon,
  List,
  getPreferenceValues,
} from "@raycast/api";
import { useEffect, useState } from "react";
import { RecentCapture, listCaptures } from "./capture";

export default function RecentCaptures() {
  const { appId } = getPreferenceValues<Preferences>();
  const [captures, setCaptures] = useState<RecentCapture[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | undefined>();

  useEffect(() => {
    listCaptures(appId, 25)
      .then(setCaptures)
      .catch((e) => setError(e instanceof Error ? e.message : String(e)))
      .finally(() => setLoading(false));
  }, [appId]);

  return (
    <List isLoading={loading} searchBarPlaceholder="Recent captures">
      {error ? (
        <List.EmptyView
          icon={Icon.ExclamationMark}
          title="Lusko"
          description={error}
        />
      ) : (
        captures.map((c) => (
          <List.Item
            key={c.id}
            title={c.created.replace("T", " ").replace("Z", " UTC")}
            subtitle={c.width && c.height ? `${c.width} x ${c.height}` : ""}
            accessories={[{ text: c.kind }]}
            icon={c.kind === "recording" ? Icon.Video : Icon.Image}
            actions={
              <ActionPanel>
                <Action.CopyToClipboard title="Copy Id" content={c.id} />
              </ActionPanel>
            }
          />
        ))
      )}
    </List>
  );
}
