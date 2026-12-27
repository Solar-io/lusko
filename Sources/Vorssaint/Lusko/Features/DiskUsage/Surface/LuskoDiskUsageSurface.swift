// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Disk Usage, the surfaces: the `LuskoSettingsSurface` claim made good, the app window (`LuskoAppSurface`) and its
// views. APP-ONLY (the test glob does not descend into `Surface/`), so the claim is checked where it can be:
// `--config-validate` in the real app.
//
// Layout: a toolbar (where to scan, Back / Forward / Enclosing folder, breadcrumbs, the view switch, Rescan / Stop), the
// status line, then the chart (ring or treemap) with the sortable table beside it, or Miller columns. Clicking a
// folder slice drills in; "Other" slices open in place. Right-click or drag a row for Open, Reveal in Finder, Copy Path
// and Move to Trash (which always asks). Layout and numbers come from the pure `LuskoDU*` types.

import AppKit
import SwiftUI

extension LuskoDiskUsageFeature: LuskoSettingsSurface {
    @MainActor
    static func settingsView(instanceID: String) -> AnyView {
        AnyView(LuskoDiskUsageSettingsPage())
    }
}

extension LuskoDiskUsageFeature: LuskoAppSurface {
    @MainActor
    static func appView() -> AnyView {
        AnyView(LuskoDiskUsageWindowView())
    }
}

/// Disk Usage has nothing to set outside its window: the page says what it reads and what it asks before. Open is in the page header.
struct LuskoDiskUsageSettingsPage: View {
    var body: some View {
        LuskoAppNotePage(note: LuskoDiskUsageStrings.settingsNote)
    }
}

private func swiftColor(_ c: LuskoDUColor) -> Color {
    // HSL to HSB.
    let v = c.lightness + c.saturation * min(c.lightness, 1 - c.lightness)
    let s = v == 0 ? 0 : 2 * (1 - c.lightness / v)
    return Color(hue: c.hue / 360, saturation: s, brightness: v)
}

// MARK: - Window

struct LuskoDiskUsageWindowView: View {
    @ObservedObject private var model = LuskoDiskUsageModel.shared

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            statusBar
            Divider()
            content
        }
        .background(LuskoTheme.window)
    }

    // MARK: Toolbar

    private var toolbar: some View {
        HStack(spacing: 8) {
            Menu {
                Button(LuskoDiskUsageStrings.home) { model.scanHome() }
                Divider()
                ForEach(LuskoDiskUsageModel.volumes(), id: \.path) { volume in
                    Button(volume.name) { model.scan(path: volume.path) }
                }
            } label: {
                Text(LuskoDiskUsageStrings.volumes)
            }
            .fixedSize()
            .accessibilityIdentifier("diskUsage.volumes")

            Button(LuskoDiskUsageStrings.chooseFolder) { model.chooseFolder() }
                .accessibilityIdentifier("diskUsage.choose")

            Divider().frame(height: 18)

            Button { model.goBack() } label: { Image(systemName: "chevron.left") }
                .help(LuskoDiskUsageStrings.back)
                .keyboardShortcut("[", modifiers: .command)
                .disabled(!model.history.canBack)
                .accessibilityLabel(LuskoDiskUsageStrings.back)
            Button { model.goForward() } label: { Image(systemName: "chevron.right") }
                .help(LuskoDiskUsageStrings.forward)
                .keyboardShortcut("]", modifiers: .command)
                .disabled(!model.history.canForward)
                .accessibilityLabel(LuskoDiskUsageStrings.forward)
            Button { model.goUp() } label: { Image(systemName: "arrow.up") }
                .help(LuskoDiskUsageStrings.enclosing)
                .keyboardShortcut(.upArrow, modifiers: .command)
                .disabled(model.drill.isEmpty)
                .accessibilityLabel(LuskoDiskUsageStrings.enclosing)

            breadcrumbs

            Spacer(minLength: 8)

            Picker("", selection: $model.mode) {
                Text(LuskoDiskUsageStrings.viewRing).tag(LuskoDUViewMode.ring)
                Text(LuskoDiskUsageStrings.viewTreemap).tag(LuskoDUViewMode.treemap)
                Text(LuskoDiskUsageStrings.viewColumns).tag(LuskoDUViewMode.columns)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 210)
            .accessibilityIdentifier("diskUsage.mode")

            if model.isRunning {
                Button(LuskoDiskUsageStrings.stop) { model.stop() }
                    .accessibilityIdentifier("diskUsage.stop")
            } else {
                Button(LuskoDiskUsageStrings.rescan) { model.rescan() }
                    .disabled(model.root == nil)
                    .accessibilityIdentifier("diskUsage.rescan")
            }

            if let item = selectedItem, item.isReal {
                Button { model.confirmAndTrash(item) } label: { Image(systemName: "trash") }
                    .keyboardShortcut(.delete, modifiers: .command)
                    .help(LuskoDiskUsageStrings.moveToTrash)
                    .accessibilityLabel(LuskoDiskUsageStrings.moveToTrash)
            }
        }
        .padding(10)
    }

    private var breadcrumbs: some View {
        let parts = model.drill.split(separator: "/").map(String.init)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                if model.root != nil {
                    Button(model.rootName) { model.drillInto("") }
                        .buttonStyle(.link)
                    ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                        Text("/").foregroundStyle(LuskoTheme.muted)
                        Button(part) { model.drillInto(parts.prefix(index + 1).joined(separator: "/")) }
                            .buttonStyle(.link)
                    }
                }
            }
            .font(.system(size: 12))
        }
        .frame(maxWidth: 360)
    }

    private var statusBar: some View {
        HStack(spacing: 8) {
            if model.isRunning { ProgressView().controlSize(.small) }
            Text(model.root == nil ? "" : model.statusLine)
                .font(.system(size: 12))
                .foregroundStyle(LuskoTheme.muted)
                .lineLimit(2)
            Spacer()
            if let message = model.message {
                Text(message)
                    .font(.system(size: 12))
                    .foregroundStyle(model.messageIsError ? Color.red : LuskoTheme.muted)
                    .lineLimit(2)
            }
            if let node = model.drillNode {
                Text("\(LuskoDU.formatSize(node.bytes)) · \(LuskoDiskUsageStrings.itemCount(node.files))")
                    .font(.system(size: 12, weight: .semibold))
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .frame(minHeight: 30)
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        if model.tree == nil {
            VStack(spacing: 6) {
                Image(systemName: "chart.pie").font(.system(size: 30)).foregroundStyle(LuskoTheme.muted)
                Text(model.isRunning ? LuskoDiskUsageStrings.title : LuskoDiskUsageStrings.emptyTitle)
                    .font(.system(size: 14, weight: .semibold))
                if !model.isRunning {
                    Text(LuskoDiskUsageStrings.emptyDetail).font(.system(size: 12)).foregroundStyle(LuskoTheme.muted)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.mode == .columns {
            LuskoDiskUsageColumnsView(model: model)
        } else {
            HStack(spacing: 0) {
                LuskoDiskUsageChartView(model: model)
                    .frame(minWidth: 320)
                Divider()
                LuskoDiskUsageTableView(model: model)
                    .frame(minWidth: 340)
            }
        }
    }

    private var selectedItem: LuskoDUItem? { model.selectedItem }
}

extension LuskoDiskUsageModel {
    /// What is picked in the table or the columns, as an item.
    var selectedItem: LuskoDUItem? {
        guard let rel = selection, let tree else { return nil }
        let rows = LuskoDU.tableRows(tree: tree, topFiles: topFiles, rel: drill, expanded: expanded, sort: sort)
        if let row = rows.first(where: { $0.item.rel == rel }) { return row.item }
        let cols = LuskoDU.columns(tree: tree, topFiles: topFiles, rel: drill, path: columnPath)
        return cols.flatMap(\.items).first { $0.rel == rel }
    }
}

/// How the charts are coloured inside Cleaner: the steps of its file map, the biggest folder strongest and paler from the
/// middle outward, instead of a hue per folder. The colours come from the theme, so the charts change with it.
struct LuskoDiskUsageTint {
    let fills: [Color]
    let inks: [Color]
    /// "Other", and files too small to draw.
    let rest: Color
    let restInk: Color
    let edge: Color
    let picked: Color

    /// Nil for the rest.
    func shade(rank: Int, level: Int, item: LuskoDUItem) -> Int? {
        if item.kind == .other || item.kind == .rest { return nil }
        let first = rank < fills.count - 1 ? fills.count - 1 - rank : rank % 2
        return max(0, first - (level - 1))
    }

    func fill(_ shade: Int?) -> Color { shade.map { fills[$0] } ?? rest }
    func ink(_ shade: Int?) -> Color { shade.map { inks[$0] } ?? restInk }
}

// MARK: - Item actions

struct LuskoDiskUsageItemMenu: View {
    let model: LuskoDiskUsageModel
    let item: LuskoDUItem

    var body: some View {
        if item.isReal {
            Button(LuskoDiskUsageStrings.open) { model.open(item) }
            Button(LuskoDiskUsageStrings.reveal) { model.reveal(item) }
            Button(LuskoDiskUsageStrings.copyPath) { model.copyPath(item) }
            if item.kind == .dir {
                Button(LuskoDiskUsageStrings.scanThis) { model.scanFolder(item) }
            }
            Divider()
            Button(LuskoDiskUsageStrings.moveToTrash, role: .destructive) { model.confirmAndTrash(item) }
        }
    }
}

private func describe(_ item: LuskoDUItem, of parentBytes: Int64) -> String {
    let share = parentBytes > 0 ? Double(item.bytes) / Double(parentBytes) * 100 : 0
    return "\(item.name)  ·  \(LuskoDU.formatSize(item.bytes))  ·  \(String(format: "%.1f", locale: MetricFormat.locale, share))%"
}

// MARK: - Chart

private final class LuskoDiskUsageChartCache {
    var key = ""
    var arcs: [LuskoDUArc] = []
    var rects: [LuskoDURect] = []
}

struct LuskoDiskUsageChartView: View {
    @ObservedObject var model: LuskoDiskUsageModel
    /// Cleaner's colours instead of the window's: see `LuskoDiskUsageTint`.
    var tint: LuskoDiskUsageTint?
    @State private var cache = LuskoDiskUsageChartCache()
    @State private var hoverRel: String?
    @State private var hoverText = ""

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                let size = geo.size
                let _ = refresh(size)
                Canvas { context, canvasSize in
                    if let tint {
                        if model.mode == .ring { drawTintedRing(context, canvasSize, tint) } else { drawTintedTreemap(context, tint) }
                    } else if model.mode == .ring {
                        drawRing(context, canvasSize)
                    } else {
                        drawTreemap(context, canvasSize)
                    }
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let point):
                        let item = item(at: point, size: size)
                        hoverRel = item?.rel
                        // The middle of the ring is the folder itself, which Cleaner names above.
                        hoverText = item.map { $0.name.isEmpty && tint != nil ? "" : describe($0, of: parentBytes(of: $0)) } ?? ""
                    case .ended:
                        hoverRel = nil; hoverText = ""
                    }
                }
                .gesture(SpatialTapGesture().onEnded { value in
                    if let item = item(at: value.location, size: size) { activate(item) }
                })
                .contextMenu {
                    if let rel = hoverRel, let item = itemByRel(rel) { LuskoDiskUsageItemMenu(model: model, item: item) }
                }
                .accessibilityLabel(LuskoDiskUsageStrings.title)
            }
            Text(hoverText.isEmpty ? " " : hoverText)
                .font(.system(size: 12))
                .foregroundStyle(LuskoTheme.muted)
                .lineLimit(1)
                .padding(.vertical, 6)
        }
    }

    private func refresh(_ size: CGSize) {
        guard let tree = model.drillNode else { cache.key = ""; cache.arcs = []; cache.rects = []; return }
        let key = "\(model.mode)|\(model.drill)|\(Int(size.width))x\(Int(size.height))|\(tree.bytes)|\(tree.files)|"
            + "\(model.topFiles.count)|\(model.topFiles.first?.size ?? 0)|\(model.expandedOther.sorted().joined(separator: ","))"
        if cache.key == key { return }
        cache.key = key
        let radius = max(10, Double(min(size.width, size.height)) / 2 - 6)
        if model.mode == .ring {
            cache.arcs = LuskoDULayout.arcs(tree: tree, radius: radius, topFiles: model.topFiles, expandOther: model.expandedOther)
            cache.rects = []
        } else {
            cache.rects = LuskoDULayout.rectangles(tree: tree, width: Double(size.width), height: Double(size.height),
                                                  topFiles: model.topFiles)
            cache.arcs = []
        }
    }

    private func item(at point: CGPoint, size: CGSize) -> LuskoDUItem? {
        if model.mode == .ring {
            return LuskoDULayout.hitArc(cache.arcs, x: Double(point.x), y: Double(point.y),
                                        width: Double(size.width), height: Double(size.height))?.item
        }
        return LuskoDULayout.hitRect(cache.rects, x: Double(point.x), y: Double(point.y))?.item
    }

    private func itemByRel(_ rel: String) -> LuskoDUItem? {
        cache.arcs.first { $0.item.rel == rel }?.item ?? cache.rects.first { $0.item.rel == rel }?.item
    }

    private func parentBytes(of item: LuskoDUItem) -> Int64 {
        model.drillNode?.bytes ?? item.bytes
    }

    private func activate(_ item: LuskoDUItem) {
        switch item.kind {
        case .dir:
            if item.rel == model.drill { model.goUp() }
            else if let node = item.node, node.files > 0 || !node.children.isEmpty { model.drillInto(item.rel) }
            else { model.selection = item.rel }
        case .file: model.selection = item.rel
        case .other:
            // "Other" is a leaf slice: clicking it opens it in place.
            if model.mode == .ring { model.expandedOther.insert(item.rel) } else { model.expanded.insert(item.rel) }
        case .rest: break
        }
    }

    // MARK: Drawing

    private func polygon(center: CGPoint, inner: Double, outer: Double, start: Double, end: Double) -> Path {
        var path = Path()
        let steps = max(2, Int(((end - start) * 180 / .pi) / 2) + 1)
        for i in 0...steps {
            let a = start + (end - start) * Double(i) / Double(steps)
            let p = CGPoint(x: center.x + cos(a) * outer, y: center.y + sin(a) * outer)
            if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        if inner > 0 {
            for i in stride(from: steps, through: 0, by: -1) {
                let a = start + (end - start) * Double(i) / Double(steps)
                path.addLine(to: CGPoint(x: center.x + cos(a) * inner, y: center.y + sin(a) * inner))
            }
        } else {
            path.addLine(to: center)
        }
        path.closeSubpath()
        return path
    }

    /// The names on the slices and the size in the middle, in Cleaner's colours.
    private func drawTintedRing(_ context: GraphicsContext, _ size: CGSize, _ tint: LuskoDiskUsageTint) {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        func outline(_ arc: LuskoDUArc) -> Path {
            polygon(center: center, inner: arc.inner, outer: arc.outer, start: arc.start, end: min(arc.end, arc.start + Double.pi * 1.9999))
        }
        for arc in cache.arcs where arc.level > 0 {
            context.fill(outline(arc), with: .color(tint.fill(tint.shade(rank: arc.branch, level: arc.level, item: arc.item))))
            context.stroke(outline(arc), with: .color(tint.edge), lineWidth: 1.5)
        }
        // Over its neighbours, or they cover half of the line.
        for arc in cache.arcs where arc.level > 0 && (arc.item.rel == hoverRel || arc.item.rel == model.selection) {
            context.stroke(outline(arc), with: .color(tint.picked), lineWidth: 2.5)
        }
        // A name follows its band and stays inside it; one that would be cut to a stub is left to the table and the line below.
        let half = 7.0
        for arc in LuskoDULayout.labelled(cache.arcs) {
            let r = arc.inner + half + 2, reach = arc.outer - 2, top = r + half
            guard reach > top else { continue }
            let sides = arc.end - arc.start < .pi ? 2 * (r - half) * tan((arc.end - arc.start) / 2) : .infinity
            let fit = Int((min(2 * (reach * reach - top * top).squareRoot(), sides) - 4) / 6.4)
            let whole = arc.item.name.count <= fit
            guard whole || fit >= 8 else { continue }
            let mid = (arc.start + arc.end) / 2
            var turned = context
            turned.translateBy(x: center.x + cos(mid) * r, y: center.y + sin(mid) * r)
            // Along the band, never upside down.
            turned.rotate(by: .radians(sin(mid) > 0 ? mid - .pi / 2 : mid + .pi / 2))
            turned.draw(Text(verbatim: whole ? arc.item.name : arc.item.name.prefix(fit - 1) + "…").font(.system(size: 11, weight: .medium))
                .foregroundColor(tint.ink(tint.shade(rank: arc.branch, level: arc.level, item: arc.item))), at: .zero)
        }
        // The page says it large; here only while it fits the hole.
        if let root = cache.arcs.first {
            let size = LuskoDU.formatSize(root.item.bytes)
            if Double(size.count) * 6.6 < 2 * root.outer - 4 {
                context.draw(Text(verbatim: size).font(.system(size: 12, weight: .semibold)).foregroundColor(tint.picked), at: center)
            }
        }
    }

    private func drawTintedTreemap(_ context: GraphicsContext, _ tint: LuskoDiskUsageTint) {
        var rank = -1
        for (index, rect) in cache.rects.enumerated() where rect.level > 0 {
            if rect.level == 1 { rank += 1 }
            let r = CGRect(x: rect.x, y: rect.y, width: rect.w, height: rect.h).insetBy(dx: 0.75, dy: 0.75)
            guard r.width > 0, r.height > 0 else { continue }
            let on = rect.item.rel == hoverRel || rect.item.rel == model.selection
            let path = Path(roundedRect: r, cornerRadius: min(4, min(r.width, r.height) / 3))
            let shade = tint.shade(rank: rank, level: rect.level, item: rect.item)
            context.fill(path, with: .color(tint.fill(shade)))
            context.stroke(path, with: .color(on ? tint.picked : tint.edge), lineWidth: on ? 2.5 : 1)
            // What is in a folder follows it and covers it, name and all.
            let leaf = index + 1 >= cache.rects.count || cache.rects[index + 1].level <= rect.level
            if leaf, rect.w > 74, rect.h > 24 {
                var clipped = context
                clipped.clip(to: Path(r.insetBy(dx: 5, dy: 2)))
                let fit = max(4, Int((r.width - 12) / 6.6)), name = rect.item.name
                clipped.draw(Text(verbatim: name.count <= fit ? name : name.prefix(fit - 1) + "…")
                                .font(.system(size: 11.5, weight: .medium)).foregroundColor(tint.ink(shade)),
                             at: CGPoint(x: r.minX + 6, y: r.minY + 5), anchor: .topLeading)
            }
        }
    }

    private func drawRing(_ context: GraphicsContext, _ size: CGSize) {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        for arc in cache.arcs {
            let on = arc.item.rel == hoverRel || arc.item.rel == model.selection
            let path = polygon(center: center, inner: arc.inner, outer: arc.outer, start: arc.start, end: min(arc.end, arc.start + Double.pi * 1.9999))
            context.fill(path, with: .color(swiftColor(LuskoDULayout.color(arc))))
            context.stroke(path, with: .color(on ? .white : .white.opacity(0.35)), lineWidth: on ? 2.5 : 1)
        }
        for arc in LuskoDULayout.labelled(cache.arcs) {
            let mid = (arc.start + arc.end) / 2, r = (arc.inner + arc.outer) / 2
            let room = min((arc.end - arc.start) * r, (arc.outer - arc.inner) * 1.8) - 8
            if room < 20 { continue }
            // Horizontal text kept inside its own band: roughly 6 pt per character at 11 pt.
            var name = arc.item.name
            let fit = max(3, Int(room / 6))
            if name.count > fit { name = String(name.prefix(fit - 1)) + "…" }
            let text = Text(name).font(.system(size: 11)).foregroundColor(.white)
            context.draw(text, at: CGPoint(x: center.x + cos(mid) * r, y: center.y + sin(mid) * r))
        }
        if let root = cache.arcs.first {
            let label = Text(LuskoDU.formatSize(root.item.bytes)).font(.system(size: 13, weight: .semibold)).foregroundColor(.white)
            context.draw(label, at: center)
        }
    }

    private func drawTreemap(_ context: GraphicsContext, _ size: CGSize) {
        for (index, rect) in cache.rects.enumerated() {
            let r = CGRect(x: rect.x, y: rect.y, width: rect.w, height: rect.h)
            let on = rect.item.rel == hoverRel || rect.item.rel == model.selection
            context.fill(Path(r), with: .color(swiftColor(LuskoDULayout.treemapColor(index: index, item: rect.item))))
            context.stroke(Path(r), with: .color(on ? .white : .white.opacity(0.5)), lineWidth: on ? 2.5 : 1)
            if rect.level > 0 && rect.w > 85 && rect.h > 22 {
                let name = rect.item.name.isEmpty ? "Folder" : rect.item.name
                let text = Text(name).font(.system(size: 12)).foregroundColor(.white)
                context.draw(text, at: CGPoint(x: rect.x + 6, y: rect.y + 10), anchor: .leading)
            }
        }
    }
}

// MARK: - Table

struct LuskoDiskUsageTableView: View {
    @ObservedObject var model: LuskoDiskUsageModel
    /// Cleaner's larger rows. It also leaves the count of files out where names need the room.
    var roomy = false
    var showsFiles = true

    var body: some View {
        let rows = model.tree.map {
            LuskoDU.tableRows(tree: $0, topFiles: model.topFiles, rel: model.drill, expanded: model.expanded, sort: model.sort)
        } ?? []
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                header(LuskoDiskUsageStrings.colName, .name).frame(maxWidth: .infinity, alignment: .leading)
                header(LuskoDiskUsageStrings.colSize, .size).frame(width: 78, alignment: .trailing)
                if showsFiles { header(LuskoDiskUsageStrings.colFiles, .files).frame(width: 64, alignment: .trailing) }
                Text(LuskoDiskUsageStrings.colShare).frame(width: 50, alignment: .trailing)
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(LuskoTheme.muted)
            .padding(.horizontal, 12).padding(.vertical, 6)
            Divider()
            if rows.isEmpty {
                Text(LuskoDiskUsageStrings.nothingHere)
                    .font(.system(size: 12)).foregroundStyle(LuskoTheme.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(rows, id: \.item.rel) { row in
                            rowView(row)
                            Divider()
                        }
                    }
                }
            }
        }
    }

    private func header(_ title: String, _ key: LuskoDUSortKey) -> some View {
        Button {
            if model.sort.key == key { model.sort.ascending.toggle() } else { model.sort = LuskoDUSort(key: key, ascending: key == .name) }
        } label: {
            HStack(spacing: 2) {
                Text(title)
                if model.sort.key == key { Image(systemName: model.sort.ascending ? "chevron.up" : "chevron.down").font(.system(size: 8)) }
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("diskUsage.sort.\(key.rawValue)")
    }

    private func rowView(_ row: LuskoDURow) -> some View {
        let item = row.item
        let selected = model.selection == item.rel
        let share = row.parentBytes > 0 ? Double(item.bytes) / Double(row.parentBytes) : 0
        return HStack(spacing: 8) {
            HStack(spacing: 4) {
                Color.clear.frame(width: CGFloat(row.depth) * 14, height: 1)
                if row.expandable {
                    Button { model.toggleExpanded(item.rel) } label: {
                        Image(systemName: row.expanded ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .bold))
                    }
                    .buttonStyle(.plain).frame(width: 12)
                } else {
                    Color.clear.frame(width: 12, height: 1)
                }
                Image(systemName: icon(item)).foregroundStyle(LuskoTheme.muted).frame(width: 16)
                Text(item.name).lineLimit(1).truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(LuskoDU.formatSize(item.bytes)).frame(width: 78, alignment: .trailing)
            if showsFiles {
                Text(LuskoDU.fmtCount(item.files)).frame(width: 64, alignment: .trailing).foregroundStyle(LuskoTheme.muted)
            }
            Text(String(format: "%.1f%%", locale: MetricFormat.locale, share * 100)).frame(width: 50, alignment: .trailing).foregroundStyle(LuskoTheme.muted)
        }
        .font(.system(size: roomy ? 13 : 12))
        .padding(.horizontal, 12).padding(.vertical, roomy ? 7 : 5)
        .background(selected ? LuskoTheme.accentSoft : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { drill(item) }
        .onTapGesture { model.selection = item.rel }
        .contextMenu { LuskoDiskUsageItemMenu(model: model, item: item) }
        .onDrag {
            if item.isReal { return NSItemProvider(object: URL(fileURLWithPath: model.absolutePath(item.rel)) as NSURL) }
            return NSItemProvider()
        }
    }

    private func icon(_ item: LuskoDUItem) -> String {
        switch item.kind {
        case .dir: return "folder"
        case .file: return "doc"
        case .rest: return "doc.on.doc"
        case .other: return "square.stack"
        }
    }

    private func drill(_ item: LuskoDUItem) {
        if item.kind == .dir, let node = item.node, node.files > 0 || !node.children.isEmpty { model.drillInto(item.rel) }
        else if item.kind == .other { model.toggleExpanded(item.rel) }
        else if item.kind == .file { model.open(item) }
    }
}

// MARK: - Columns

struct LuskoDiskUsageColumnsView: View {
    @ObservedObject var model: LuskoDiskUsageModel

    var body: some View {
        let columns = model.tree.map {
            LuskoDU.columns(tree: $0, topFiles: model.topFiles, rel: model.drill, path: model.columnPath)
        } ?? []
        ScrollView(.horizontal) {
            HStack(spacing: 0) {
                ForEach(Array(columns.enumerated()), id: \.offset) { index, column in
                    VStack(spacing: 0) {
                        Text(column.title.isEmpty ? model.rootName : column.title)
                            .font(.system(size: 11, weight: .semibold)).foregroundStyle(LuskoTheme.muted)
                            .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).padding(8)
                        Divider()
                        ScrollView {
                            LazyVStack(spacing: 0) {
                                ForEach(column.items, id: \.rel) { item in cell(item, column: index, parentBytes: column.parentBytes) }
                            }
                        }
                    }
                    .frame(width: 280)
                    Divider()
                }
            }
        }
    }

    private func cell(_ item: LuskoDUItem, column: Int, parentBytes: Int64) -> some View {
        let selected = model.columnPath.indices.contains(column) && model.columnPath[column] == item.rel
        let share = parentBytes > 0 ? Double(item.bytes) / Double(parentBytes) : 0
        return VStack(alignment: .leading, spacing: 3) {
            HStack {
                Image(systemName: item.kind == .dir ? "folder" : (item.kind == .file ? "doc" : "square.stack"))
                    .foregroundStyle(LuskoTheme.muted)
                Text(item.name).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text(LuskoDU.formatSize(item.bytes)).foregroundStyle(LuskoTheme.muted)
            }
            GeometryReader { geo in
                Capsule().fill(LuskoTheme.accent.opacity(0.6)).frame(width: max(2, geo.size.width * share), height: 3)
            }
            .frame(height: 3)
        }
        .font(.system(size: 12))
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(selected ? LuskoTheme.accentSoft : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture { model.selectColumnItem(item.rel, column: column) }
        .contextMenu { LuskoDiskUsageItemMenu(model: model, item: item) }
        .onDrag {
            if item.isReal { return NSItemProvider(object: URL(fileURLWithPath: model.absolutePath(item.rel)) as NSURL) }
            return NSItemProvider()
        }
    }
}
