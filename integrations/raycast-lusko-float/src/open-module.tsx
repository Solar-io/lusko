// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko

import {
  Action,
  ActionPanel,
  Icon,
  List,
  Toast,
  getPreferenceValues,
  showToast,
} from "@raycast/api";
import { useCallback, useEffect, useState } from "react";
import { LuskoModule, listModules, openModule } from "./lusko";

const KIND_TITLES: Record<LuskoModule["kind"], string> = {
  web: "Web Apps",
  tool: "Tools",
  settings: "Settings",
};

export default function OpenLuskoModule() {
  return <ModuleList kinds={["web", "tool", "settings"]} />;
}

export function ModuleList({
  kinds,
  placeholder = "Open a Lusko module",
}: {
  kinds: readonly LuskoModule["kind"][];
  placeholder?: string;
}) {
  const { appId } = getPreferenceValues<Preferences>();
  const [modules, setModules] = useState<LuskoModule[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | undefined>();

  const reload = useCallback(async () => {
    setLoading(true);
    try {
      setModules(await listModules(appId));
      setError(undefined);
    } catch (e) {
      setModules([]);
      setError(e instanceof Error ? e.message : String(e));
    } finally {
      setLoading(false);
    }
  }, [appId]);

  useEffect(() => {
    void reload();
  }, [reload]);

  async function open(module: LuskoModule) {
    try {
      await openModule(appId, module.address);
    } catch (e) {
      await showToast({
        style: Toast.Style.Failure,
        title: "Lusko",
        message: e instanceof Error ? e.message : String(e),
      });
    }
  }

  return (
    <List isLoading={loading} searchBarPlaceholder={placeholder}>
      {error ? (
        <List.EmptyView
          icon={Icon.ExclamationMark}
          title="Could not reach Lusko"
          description={error}
        />
      ) : (
        <List.EmptyView icon={Icon.AppWindow} title="No modules" />
      )}
      {kinds.map((kind) => (
        <List.Section key={kind} title={KIND_TITLES[kind]}>
          {modules
            .filter((m) => m.kind === kind)
            .map((m) => (
              <List.Item
                key={m.address}
                icon={Icon.AppWindow}
                title={m.title}
                actions={
                  <ActionPanel>
                    <Action
                      title="Open"
                      icon={Icon.ArrowRight}
                      onAction={() => open(m)}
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
        </List.Section>
      ))}
    </List>
  );
}
