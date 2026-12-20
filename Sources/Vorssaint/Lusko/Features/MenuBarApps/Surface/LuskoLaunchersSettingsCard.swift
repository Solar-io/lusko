// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Settings card for "Launchers in the Menu Bar", under the apps card on the
// Monitor page. Each launcher is one menu bar icon: a single launcher runs one
// item on click, a menu launcher opens a menu of the items you add. Items are
// apps, scripts, files, folders or URLs. Plain English strings, like the other
// fork-only pages.
//
// Launchers, and the items inside a menu launcher, reorder by dragging their
// grip or with the up and down arrows (the arrows stay for the keyboard and
// VoiceOver). A drop is the arrows' own move (`LuskoLauncherModel.moving`), and
// a line shows where the row will land. Reordering never approves anything.

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct LuskoLaunchersSettingsCard: View {
    @State private var list: [LuskoLauncher] = LuskoLaunchers.storedList()
    @State private var expanded: Set<UUID> = []
    @State private var installed: [InstalledApps.InstalledApp] = []
    /// A shell, AppleScript or URL item being typed in.
    @State private var draft: Draft?
    /// The row a drag started from. Set when the drag starts; a drop checks the
    /// dragged text against it, so a drag let go somewhere else cannot move
    /// anything later.
    @State private var dragging: LauncherDrag?
    /// The row the pointer is over during a drag, for the drop line.
    @State private var dropTarget: LauncherDrag?
    /// Whether a grip's open-hand cursor is on the cursor stack.
    @State private var gripCursorPushed = false

    private struct Draft: Identifiable {
        let id = UUID()
        let launcherID: UUID
        var item: LuskoLauncherItem
        let isNew: Bool
    }

    private static let symbols = ["bolt.fill", "play.fill", "arrow.clockwise", "terminal", "gearshape",
                                  "server.rack", "power", "folder", "link", "star.fill", "hammer", "paperplane"]

    var body: some View {
        SettingsCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Build your own menu bar icons. A single icon runs one thing when you click it. A menu icon opens a list of the things you choose: apps, scripts (for example one that restarts a service), files, folders or links. Scripts run as you, only when you click them, and a failure shows its output.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if list.isEmpty {
                    Text("No launchers yet.").foregroundStyle(.secondary)
                } else {
                    VStack(spacing: Self.launcherSpacing) {
                        ForEach(Array(list.enumerated()), id: \.element.id) { index, launcher in
                            let token = LauncherDrag.launcher(launcher.id)
                            launcherBox(index: index, launcher: launcher)
                                .overlay(alignment: dropEdge(onto: token) ?? .top) {
                                    dropLine(onto: token, gap: Self.launcherSpacing)
                                }
                                .onDrop(of: [UTType.plainText], delegate: LauncherDropDelegate(
                                    target: token, dragging: $dragging, dropTarget: $dropTarget, perform: drop))
                        }
                    }
                }

                HStack {
                    Button("New Single Icon") { create(.single) }
                    Button("New Menu Icon") { create(.menu) }
                    Spacer()
                }
            }
        }
        .onAppear {
            reload()
            if installed.isEmpty {
                installed = InstalledApps.installedApplications()
                    .filter { $0.bundleID != nil }
                    .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in reload() }
        .sheet(item: $draft) { draftSheet($0) }
    }

    // MARK: Launcher

    private func launcherBox(index: Int, launcher: LuskoLauncher) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                grip(.launcher(launcher.id), enabled: list.count > 1) {
                    dragPreview(icon: launcher.icon, item: launcher.items.first, title: launcher.name)
                }
                iconView(launcher.icon, item: launcher.items.first, size: 20)
                    .frame(width: 22, height: 22)
                TextField("Name", text: nameBinding(launcher))
                    .textFieldStyle(.roundedBorder)
                Picker("", selection: styleBinding(launcher)) {
                    Text("Single").tag(LuskoLauncher.Style.single)
                    Text("Menu").tag(LuskoLauncher.Style.menu)
                }
                .pickerStyle(.segmented).frame(width: 130).labelsHidden()
                Button { moveLauncher(index, -1) } label: { Image(systemName: "chevron.up") }
                    .disabled(index == 0)
                    .help("Move up")
                    .accessibilityLabel("Move \(launcher.name) up")
                Button { moveLauncher(index, 1) } label: { Image(systemName: "chevron.down") }
                    .disabled(index == list.count - 1)
                    .help("Move down")
                    .accessibilityLabel("Move \(launcher.name) down")
                Button { toggleExpanded(launcher.id) } label: {
                    Image(systemName: expanded.contains(launcher.id) ? "chevron.down.circle" : "slider.horizontal.3")
                }
                .help("Edit icon and items")
                Button { save(LuskoLauncherModel.removing(launcher.id, from: list)) } label: {
                    Image(systemName: "minus.circle")
                }
                .help("Remove this icon")
            }
            .buttonStyle(.borderless)

            if expanded.contains(launcher.id) {
                iconPicker(launcher)
                itemsSection(launcher)
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
    }

    private func iconPicker(_ launcher: LuskoLauncher) -> some View {
        HStack(spacing: 8) {
            Text("Icon").foregroundStyle(.secondary)
            Menu("Symbol") {
                ForEach(Self.symbols, id: \.self) { name in
                    Button { setIcon(.init(style: .symbol, value: name), on: launcher) } label: {
                        Label(name, systemImage: name)
                    }
                }
            }
            .menuStyle(.borderlessButton).fixedSize()
            TextField("SF Symbol name", text: Binding(
                get: { launcher.icon.style == .symbol ? launcher.icon.value : "" },
                set: { setIcon(.init(style: .symbol, value: $0), on: launcher) }))
                .textFieldStyle(.roundedBorder).frame(maxWidth: 170)
            Button("Image\u{2026}") {
                if let url = chooseFile(types: [.image]) { setIcon(.init(style: .image, value: url.path), on: launcher) }
            }
            if launcher.style == .single, launcher.items.first?.kind == .app {
                Button("Use App Icon") { setIcon(.init(style: .appIcon, value: ""), on: launcher) }
            }
            Spacer()
        }
        .font(.callout)
    }

    // MARK: Items

    private func itemsSection(_ launcher: LuskoLauncher) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(launcher.style == .single ? "Runs when clicked" : "Items in the menu")
                .font(.caption).foregroundStyle(.secondary)
            if launcher.items.isEmpty {
                Text("Nothing added yet.").foregroundStyle(.secondary).font(.callout)
            }
            VStack(alignment: .leading, spacing: Self.itemSpacing) {
                ForEach(Array(launcher.items.enumerated()), id: \.element.id) { index, item in
                    let token = LauncherDrag.item(launcher: launcher.id, item: item.id)
                    itemRow(launcher: launcher, index: index, item: item)
                        .overlay(alignment: dropEdge(onto: token) ?? .top) {
                            dropLine(onto: token, gap: Self.itemSpacing)
                        }
                        .onDrop(of: [UTType.plainText], delegate: LauncherDropDelegate(
                            target: token, dragging: $dragging, dropTarget: $dropTarget, perform: drop))
                }
            }
            addItemMenu(launcher)
        }
    }

    private func itemRow(launcher: LuskoLauncher, index: Int, item: LuskoLauncherItem) -> some View {
        HStack(spacing: 8) {
            grip(.item(launcher: launcher.id, item: item.id), enabled: launcher.items.count > 1) {
                dragPreview(icon: item.icon, item: item, title: LuskoLauncherModel.displayName(of: item))
            }
            iconView(item.icon, item: item, size: 16).frame(width: 18, height: 18)
            TextField(LuskoLauncherModel.displayName(of: item), text: Binding(
                get: { item.name },
                set: { newName in
                    var changed = item; changed.name = newName
                    replaceItem(changed, in: launcher)
                }))
                .textFieldStyle(.roundedBorder)
            Text(kindLabel(item.kind)).font(.caption).foregroundStyle(.secondary)
            if item.kind == .shell || item.kind == .appleScript || item.kind == .url {
                Button { draft = Draft(launcherID: launcher.id, item: item, isNew: false) } label: {
                    Image(systemName: "pencil")
                }
                .help("Edit")
            }
            Button { moveItem(index, -1, in: launcher) } label: { Image(systemName: "chevron.up") }
                .disabled(index == 0)
                .help("Move up")
                .accessibilityLabel("Move \(LuskoLauncherModel.displayName(of: item)) up")
            Button { moveItem(index, 1, in: launcher) } label: { Image(systemName: "chevron.down") }
                .disabled(index == launcher.items.count - 1)
                .help("Move down")
                .accessibilityLabel("Move \(LuskoLauncherModel.displayName(of: item)) down")
            Button {
                var copy = launcher
                copy.items.removeAll { $0.id == item.id }
                save(LuskoLauncherModel.replacing(copy, in: list))
            } label: { Image(systemName: "minus.circle") }
                .help("Remove")
        }
        .buttonStyle(.borderless)
    }

    private func addItemMenu(_ launcher: LuskoLauncher) -> some View {
        Menu("Add Item") {
            Menu("App") {
                ForEach(installed) { app in
                    Button(app.name) {
                        add(LuskoLauncherItem(kind: .app, name: app.name, target: app.bundleID ?? app.url.path),
                            to: launcher)
                    }
                }
            }
            Button("App from disk\u{2026}") {
                if let url = chooseFile(types: [.applicationBundle], directory: "/Applications") {
                    add(LuskoLauncherItem(kind: .app, name: "", target: Bundle(url: url)?.bundleIdentifier ?? url.path),
                        to: launcher)
                }
            }
            Divider()
            Button("Script file\u{2026}") {
                if let url = chooseFile(types: []) {
                    add(LuskoLauncherItem(kind: .scriptFile, name: "", target: url.path), to: launcher)
                }
            }
            Button("Shell command\u{2026}") {
                draft = Draft(launcherID: launcher.id, item: LuskoLauncherItem(kind: .shell, name: "", target: ""), isNew: true)
            }
            Button("AppleScript\u{2026}") {
                draft = Draft(launcherID: launcher.id, item: LuskoLauncherItem(kind: .appleScript, name: "", target: ""), isNew: true)
            }
            Divider()
            Button("File\u{2026}") {
                if let url = chooseFile(types: []) { add(LuskoLauncherItem(kind: .file, name: "", target: url.path), to: launcher) }
            }
            Button("Folder\u{2026}") {
                if let url = chooseFile(types: [], folders: true) {
                    add(LuskoLauncherItem(kind: .folder, name: "", target: url.path), to: launcher)
                }
            }
            Button("URL\u{2026}") {
                draft = Draft(launcherID: launcher.id, item: LuskoLauncherItem(kind: .url, name: "", target: "https://"), isNew: true)
            }
        }
        .menuStyle(.borderlessButton).fixedSize()
    }

    private func draftSheet(_ draft: Draft) -> some View {
        DraftEditor(draft: draft.item) { saved in
            if let saved, let launcher = list.first(where: { $0.id == draft.launcherID }) {
                // Typed here by the user, so approved, but only a new item or a changed target: saving an imported
                // item unchanged must not approve it, so its click-time confirmation still runs. (Renaming never does.)
                if draft.isNew || saved.target != draft.item.target || saved.kind != draft.item.kind {
                    LuskoLauncherRunner.approveUserMade(saved, store: LuskoLauncherApprovals.shared)
                }
                if draft.isNew { add(saved, to: launcher) } else { replaceItem(saved, in: launcher) }
            }
            self.draft = nil
        }
    }

    // MARK: Edits

    private func create(_ style: LuskoLauncher.Style) {
        let launcher = LuskoLauncher(name: style == .single ? "Launcher" : "Menu", style: style,
                                     icon: .init(style: .symbol, value: style == .single ? "bolt.fill" : "list.bullet"))
        save(LuskoLauncherModel.adding(launcher, to: list))
        expanded.insert(launcher.id)
    }

    private func add(_ item: LuskoLauncherItem, to launcher: LuskoLauncher) {
        LuskoLauncherRunner.approveUserMade(item, store: LuskoLauncherApprovals.shared)  // chosen here by the user
        var updated = LuskoLauncherModel.adding(item, to: launcher)
        // A single launcher with the default bolt takes its item's own icon.
        if updated.style == .single, updated.icon == .default { updated.icon = item.icon }
        save(LuskoLauncherModel.replacing(updated, in: list))
    }

    private func replaceItem(_ item: LuskoLauncherItem, in launcher: LuskoLauncher) {
        var copy = launcher
        copy.items = copy.items.map { $0.id == item.id ? item : $0 }
        save(LuskoLauncherModel.replacing(copy, in: list))
    }

    private func moveItem(_ index: Int, _ delta: Int, in launcher: LuskoLauncher) {
        var copy = launcher
        copy.items = LuskoLauncherModel.moving(at: index, by: delta, in: launcher.items)
        save(LuskoLauncherModel.replacing(copy, in: list))
    }

    private func moveLauncher(_ index: Int, _ delta: Int) {
        commitLauncherOrder(LuskoLauncherModel.moving(at: index, by: delta, in: list))
    }

    /// A new launcher order. The menu bar icons are rebuilt in it, once.
    private func commitLauncherOrder(_ moved: [LuskoLauncher]) {
        guard moved != list else { return }
        withAnimation(.easeOut(duration: 0.15)) { list = moved }
        LuskoLaunchers.reorder(moved)
    }

    // MARK: Drag to reorder

    private static let launcherSpacing: CGFloat = 8
    private static let itemSpacing: CGFloat = 6

    /// A drop of `source` on `target`. Rows only move among their own kind:
    /// launchers among launchers, items inside their own launcher.
    private func drop(_ source: LauncherDrag, onto target: LauncherDrag) {
        switch (source, target) {
        case let (.launcher(id), .launcher(onto)):
            commitLauncherOrder(LuskoLauncherModel.moving(id, onto: onto, in: list))
        case let (.item(launcherID, id), .item(targetLauncher, onto)) where launcherID == targetLauncher:
            guard let launcher = list.first(where: { $0.id == launcherID }) else { return }
            let moved = LuskoLauncherModel.movingItem(id, onto: onto, in: launcher)
            guard moved != launcher else { return }
            withAnimation(.easeOut(duration: 0.15)) { save(LuskoLauncherModel.replacing(moved, in: list)) }
        default:
            return
        }
    }

    /// Where the dragged row lands on `target`: below it when it came from
    /// above, above it when it came from below. Nil when no line is due.
    private func dropEdge(onto target: LauncherDrag) -> Alignment? {
        guard dropTarget == target, let dragging, dragging.canDrop(on: target),
              let from = position(of: dragging), let to = position(of: target) else { return nil }
        return from < to ? .bottom : .top
    }

    /// A row's index among the rows it can move between.
    private func position(of token: LauncherDrag) -> Int? {
        switch token {
        case .launcher(let id):
            return list.firstIndex { $0.id == id }
        case let .item(launcherID, id):
            return list.first { $0.id == launcherID }?.items.firstIndex { $0.id == id }
        }
    }

    @ViewBuilder
    private func dropLine(onto target: LauncherDrag, gap: CGFloat) -> some View {
        if let edge = dropEdge(onto: target) {
            Capsule()
                .fill(LuskoTheme.accent)
                .frame(height: 2)
                .offset(y: edge == .bottom ? gap / 2 + 1 : -(gap / 2 + 1))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// The handle a row is dragged by. Invisible and inert when there is
    /// nothing to reorder; it keeps its column so the icons stay aligned.
    private func grip<Preview: View>(_ token: LauncherDrag, enabled: Bool,
                                     @ViewBuilder preview: () -> Preview) -> some View {
        Image(systemName: "line.3.horizontal")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .frame(width: 14, height: 22)
            .contentShape(Rectangle())
            .help("Drag to reorder")
            .onHover { inside in
                // One push at a time, popped on the next exit even if the row
                // moved or the grip went inert under the pointer (a drop does both).
                if inside, enabled, !gripCursorPushed {
                    NSCursor.openHand.push()
                    gripCursorPushed = true
                } else if !inside, gripCursorPushed {
                    NSCursor.pop()
                    gripCursorPushed = false
                }
            }
            .onDrag({
                dragging = token
                return NSItemProvider(object: token.text as NSString)
            }, preview: preview)
            .opacity(enabled ? 1 : 0)
            .allowsHitTesting(enabled)
            .accessibilityHidden(true)
    }

    private func dragPreview(icon: LuskoLauncherIcon, item: LuskoLauncherItem?, title: String) -> some View {
        HStack(spacing: 6) {
            iconView(icon, item: item, size: 14).frame(width: 16, height: 16)
            Text(title.isEmpty ? "Untitled" : title)
                .font(.callout)
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(LuskoTheme.surface))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(LuskoTheme.line, lineWidth: 1))
        // The preview is laid out against the 14pt grip, which squeezed the
        // title to nothing; take the chip's own size instead.
        .fixedSize()
    }

    private func setIcon(_ icon: LuskoLauncherIcon, on launcher: LuskoLauncher) {
        var copy = launcher
        copy.icon = icon
        save(LuskoLauncherModel.replacing(copy, in: list))
    }

    private func nameBinding(_ launcher: LuskoLauncher) -> Binding<String> {
        Binding(get: { launcher.name }, set: { value in
            var copy = launcher; copy.name = value
            save(LuskoLauncherModel.replacing(copy, in: list))
        })
    }

    private func styleBinding(_ launcher: LuskoLauncher) -> Binding<LuskoLauncher.Style> {
        Binding(get: { launcher.style }, set: { value in
            save(LuskoLauncherModel.replacing(LuskoLauncherModel.setting(style: value, on: launcher), in: list))
        })
    }

    private func toggleExpanded(_ id: UUID) {
        if expanded.contains(id) { expanded.remove(id) } else { expanded.insert(id) }
    }

    private func save(_ new: [LuskoLauncher]) {
        list = new
        LuskoLaunchers.store(new)
    }

    private func reload() {
        let stored = LuskoLaunchers.storedList()
        if stored != list { list = stored }
    }

    // MARK: Helpers

    private func kindLabel(_ kind: LuskoLauncherItem.Kind) -> String {
        switch kind {
        case .app: return "App"
        case .scriptFile: return "Script file"
        case .shell: return "Shell"
        case .appleScript: return "AppleScript"
        case .file: return "File"
        case .folder: return "Folder"
        case .url: return "URL"
        }
    }

    @ViewBuilder
    private func iconView(_ icon: LuskoLauncherIcon, item: LuskoLauncherItem?, size: CGFloat) -> some View {
        if let image = LuskoLauncherArt.image(for: icon, item: item, size: size, template: false) {
            Image(nsImage: image).renderingMode(icon.style == .symbol ? .template : .original)
        } else {
            Image(systemName: "questionmark.square")
        }
    }

    private func chooseFile(types: [UTType], directory: String? = nil, folders: Bool = false) -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = types
        panel.canChooseFiles = !folders
        panel.canChooseDirectories = folders || types.contains(.applicationBundle)
        panel.allowsMultipleSelection = false
        if let directory { panel.directoryURL = URL(fileURLWithPath: directory, isDirectory: true) }
        NSApp.activate(ignoringOtherApps: true)
        return panel.runModal() == .OK ? panel.url : nil
    }
}

/// A row being dragged: a launcher, or an item inside one launcher.
private enum LauncherDrag: Hashable {
    case launcher(UUID)
    case item(launcher: UUID, item: UUID)

    /// The text the drag carries. A drop acts only when it reads the same back.
    var text: String {
        switch self {
        case .launcher(let id): return "lusko-launcher:\(id.uuidString)"
        case let .item(launcher, item): return "lusko-launcher-item:\(launcher.uuidString)/\(item.uuidString)"
        }
    }

    /// Launchers drop on launchers, items on items of the same launcher.
    func canDrop(on target: LauncherDrag) -> Bool {
        switch (self, target) {
        case (.launcher, .launcher): return self != target
        case let (.item(a, _), .item(b, _)): return a == b && self != target
        default: return false
        }
    }
}

/// One row's drop target. Nothing moves while the pointer passes over rows:
/// the line shows the landing slot and the move happens once, on the drop.
private struct LauncherDropDelegate: DropDelegate {
    let target: LauncherDrag
    @Binding var dragging: LauncherDrag?
    @Binding var dropTarget: LauncherDrag?
    let perform: (LauncherDrag, LauncherDrag) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        guard let dragging, dragging.canDrop(on: target) else { return false }
        return info.hasItemsConforming(to: [UTType.plainText])
    }

    func dropEntered(info: DropInfo) {
        dropTarget = validateDrop(info: info) ? target : nil
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: validateDrop(info: info) ? .move : .forbidden)
    }

    func dropExited(info: DropInfo) {
        if dropTarget == target { dropTarget = nil }
    }

    func performDrop(info: DropInfo) -> Bool {
        dropTarget = nil
        guard let source = dragging, source.canDrop(on: target),
              let provider = info.itemProviders(for: [UTType.plainText]).first else { return false }
        dragging = nil
        let target = target
        let perform = perform
        _ = provider.loadObject(ofClass: NSString.self) { object, _ in
            // Text dragged in from another app, after a drag of ours was let
            // go somewhere else, reads differently, and nothing moves.
            guard let text = object as? NSString, text as String == source.text else { return }
            DispatchQueue.main.async { perform(source, target) }
        }
        return true
    }
}

/// Typing in a shell command, AppleScript or URL.
private struct DraftEditor: View {
    @State var draft: LuskoLauncherItem
    let done: (LuskoLauncherItem?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            TextField("Name (shown in the menu)", text: $draft.name).textFieldStyle(.roundedBorder)
            if draft.kind == .url {
                TextField("https://\u{2026}", text: $draft.target).textFieldStyle(.roundedBorder)
            } else {
                TextEditor(text: $draft.target)
                    .font(.system(.body, design: .monospaced))
                    .frame(minWidth: 380, minHeight: 110)
                    .border(Color.secondary.opacity(0.4))
                Text(draft.kind == .shell
                     ? "Runs with zsh as you, for example: launchctl kickstart -k gui/$(id -u)/com.example.service"
                     : "Runs with osascript as you.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Cancel") { done(nil) }.keyboardShortcut(.cancelAction)
                Button("Save") { done(draft) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(draft.target.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(16)
        .frame(minWidth: 440)
    }

    private var title: String {
        switch draft.kind {
        case .shell: return "Shell command"
        case .appleScript: return "AppleScript"
        default: return "Link"
        }
    }
}
