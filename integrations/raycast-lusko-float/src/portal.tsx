// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko

import { ModuleList } from "./open-module";

/** Lusko's web portal: lists the web apps you added and opens the one you pick in its window. */
export default function Portal() {
  return <ModuleList kinds={["web"]} placeholder="Open a web app" />;
}
