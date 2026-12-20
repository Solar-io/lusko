// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko

import {
  Action,
  ActionPanel,
  Alert,
  Color,
  Icon,
  List,
  Toast,
  confirmAlert,
  getPreferenceValues,
  showToast,
} from "@raycast/api";
import { useCallback, useEffect, useState } from "react";
import { Float, listFloats, release, releaseAll, show } from "./lusko";

export default function ListFloats() {
  const { appId } = getPreferenceValues<Preferences>();
  const [floats, setFloats] = useState<Float[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | undefined>();

  const reload = useCallback(async () => {
    setLoading(true);
    try {
      setFloats(await listFloats(appId));
      setError(undefined);
    } catch (e) {
      setFloats([]);
      setError(e instanceof Error ? e.message : String(e));
    } finally {
      setLoading(false);
    }
  }, [appId]);

  useEffect(() => {
    void reload();
  }, [reload]);

  async function act(title: string, run: () => Promise<unknown>) {
    try {
      await run();
      await showToast({ style: Toast.Style.Success, title });
    } catch (e) {
      await showToast({
        style: Toast.Style.Failure,
        title: "Lusko",
        message: e instanceof Error ? e.message : String(e),
      });
    }
    await reload();
  }

  return (
    <List isLoading={loading} searchBarPlaceholder="Filter floats">
      {error ? (
        <List.EmptyView
          icon={Icon.ExclamationMark}
          title="Could not reach Lusko"
          description={error}
        />
      ) : (
        <List.EmptyView
          icon={Icon.Window}
          title="No floats"
          description="Pin a window with the Float Window command."
        />
      )}
      {floats.map((f) => (
        <List.Item
          key={f.id}
          icon={Icon.Window}
          title={f.title || f.app}
          subtitle={f.title ? f.app : undefined}
          accessories={[
            ...(f.minutesLeft !== undefined
              ? [
                  {
                    tag: {
                      value: `${f.minutesLeft} min left`,
                      color: Color.Orange,
                    },
                  },
                ]
              : []),
            { text: f.state },
          ]}
          actions={
            <ActionPanel>
              <Action
                title="Show Float"
                icon={Icon.Eye}
                onAction={() => act("Brought forward", () => show(appId, f.id))}
              />
              <Action
                title="Release Float"
                icon={Icon.XMarkCircle}
                shortcut={{ modifiers: ["cmd"], key: "backspace" }}
                onAction={() => act("Released", () => release(appId, f.id))}
              />
              <Action
                title="Release All Floats"
                icon={Icon.Trash}
                style={Action.Style.Destructive}
                onAction={async () => {
                  if (
                    await confirmAlert({
                      title: "Release all floats?",
                      primaryAction: {
                        title: "Release All",
                        style: Alert.ActionStyle.Destructive,
                      },
                    })
                  ) {
                    await act("Released all", () => releaseAll(appId));
                  }
                }}
              />
              <Action
                title="Reload"
                icon={Icon.ArrowClockwise}
                shortcut={{ modifiers: ["cmd"], key: "r" }}
                onAction={reload}
              />
            </ActionPanel>
          }
        />
      ))}
    </List>
  );
}
