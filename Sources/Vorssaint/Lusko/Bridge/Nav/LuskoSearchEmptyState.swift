// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// What the Settings sidebar shows when a search finds nothing (Astra g8zj3):
// one plain line naming the query, and two ways out. Clear search empties the
// field and keeps the cursor in it; Browse all also opens every category, so
// each installed tool is in view and Additional applications sits under them.

import SwiftUI

struct LuskoSearchEmptyState: View {
    let query: String
    let clear: () -> Void
    let browseAll: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(LuskoSearchTerms.noResults(for: query))
                .font(.system(size: 12.5))
                .foregroundStyle(LuskoTheme.ink2)
                .fixedSize(horizontal: false, vertical: true)
            // Stacked at the column's full width: side by side, the sidebar's
            // narrowest width cut "Clear search" short, and wide buttons are
            // the easier targets anyway.
            VStack(spacing: 6) {
                Button(action: browseAll) {
                    Text(LuskoSearchTerms.browseAll).frame(maxWidth: .infinity)
                }
                .buttonStyle(LuskoPillButtonStyle(prominent: true))
                .help(LuskoSearchTerms.browseAllHelp)
                .accessibilityIdentifier("lusko.search.browseAll")
                Button(action: clear) {
                    Text(LuskoSearchTerms.clearSearch).frame(maxWidth: .infinity)
                }
                .buttonStyle(LuskoPillButtonStyle())
                .accessibilityIdentifier("lusko.search.clear")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("lusko.search.empty")
    }
}
