// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The floating pad's tabs once there are more than its bar holds. Not compiled
// by the test runner (`Surface/`); the widths are in `../LuskoPadWindow.swift`.

import SwiftUI

/// Scrolls the tabs between the icon that docks the pad and the plus. The open
/// note's tab stays in sight when the pad is made narrower, and tabs that run
/// on past either end fade out instead of being cut against a button.
struct LuskoPadTabScroller<Tabs: View>: View {
    let selected: UUID?
    /// The tabs, given the width there is for them.
    @ViewBuilder let tabs: (CGFloat) -> Tabs

    @State private var room: CGFloat = 0
    @State private var extent = CGRect.zero

    private static var space: String { "pad tabs" }
    private static var fade: CGFloat { 10 }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                tabs(room)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { extent = $0 }
            }
            .coordinateSpace(name: Self.space)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { room = $0 }
            .mask {
                HStack(spacing: 0) {
                    end(hiding: -extent.minX, from: .leading)
                    Rectangle()
                    end(hiding: extent.maxX - room, from: .trailing)
                }
            }
            .onAppear { reveal(proxy) }
            .onChange(of: room) { _, _ in DispatchQueue.main.async { reveal(proxy) } }
            .onChange(of: selected) { _, _ in
                withAnimation(scrollRevealAnimation(.easeOut(duration: 0.15))) { reveal(proxy) }
            }
        }
    }

    private func reveal(_ proxy: ScrollViewProxy) {
        guard let selected else { return }
        proxy.scrollTo(selected, anchor: .center)
    }

    /// Solid with nothing beyond it, clear at the edge once tabs run on there.
    private func end(hiding hidden: CGFloat, from edge: UnitPoint) -> some View {
        LinearGradient(colors: [.black.opacity(1 - min(1, max(0, hidden / Self.fade))), .black],
                       startPoint: edge, endPoint: edge == .leading ? .trailing : .leading)
            .frame(width: Self.fade)
    }
}
