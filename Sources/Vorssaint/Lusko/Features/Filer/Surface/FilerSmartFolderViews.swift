// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Smart Folders in Library (see FilerSmartFolders.swift). APP-ONLY. A menu beside the search lists them, makes a new one (or saves the search on screen), and a band under
// the header says which one is open, with Show in the panel, Edit and Delete. Nothing here moves a file.

import SwiftUI

/// The header's Smart Folders menu.
struct FilerSmartFolderMenu: View {
    @ObservedObject var library: FilerLibraryModel
    @ObservedObject var service: FilerService
    @Binding var editing: FilerSmartFolderDraft?

    var body: some View {
        Menu {
            ForEach(service.smartFolders) { folder in
                Button { library.openSmartFolder(folder) } label: { Label(folder.title, systemImage: folder.pinned ? "pin.fill" : "folder.badge.gearshape") }
            }
            if !service.smartFolders.isEmpty { Divider() }
            if library.searching {
                Button(LuskoToolWords.text("Save this search as a Smart Folder")) { editing = FilerSmartFolderDraft(text: library.query, title: library.query) }
            }
            Button(LuskoToolWords.text("New Smart Folder\u{2026}")) { editing = FilerSmartFolderDraft() }
            if library.smartFolder != nil { Button(LuskoToolWords.text("Back to all files")) { library.openSmartFolder(nil) } }
        } label: {
            Label(LuskoToolWords.text("Smart Folders"), systemImage: "folder.badge.gearshape").font(.system(size: 12, weight: .medium))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityIdentifier("filer.library.smartFolders")
    }
}

/// The band under the header while a Smart Folder is open.
struct FilerSmartFolderBand: View {
    @ObservedObject var library: FilerLibraryModel
    @ObservedObject var service: FilerService
    @Binding var editing: FilerSmartFolderDraft?

    var body: some View {
        if let folder = library.smartFolder {
            HStack(spacing: 12) {
                Image(systemName: "folder.badge.gearshape").foregroundStyle(FilerTheme.t2).accessibilityHidden(true)
                Text(folder.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(LuskoToolWords.text("Saved search. Nothing moves.")).font(.system(size: 12)).foregroundStyle(FilerTheme.t3)
                Spacer(minLength: 8)
                Toggle(LuskoToolWords.text("Show in the panel"), isOn: Binding(
                    get: { folder.pinned },
                    set: { on in
                        var next = folder
                        next.pinned = on
                        if service.saveSmartFolder(next) { library.openSmartFolder(next) }
                    }))
                    .toggleStyle(.switch).controlSize(.small).font(.system(size: 12))
                    .accessibilityIdentifier("filer.smartFolder.pin")
                Button(LuskoToolWords.text("Edit\u{2026}")) { editing = FilerSmartFolderDraft(folder) }
                    .buttonStyle(FilerPillButtonStyle(small: true)).accessibilityIdentifier("filer.smartFolder.edit")
                Button(LuskoToolWords.text("Delete")) {
                    service.removeSmartFolder(id: folder.id)
                    library.openSmartFolder(nil)
                }
                .buttonStyle(FilerPillButtonStyle(small: true)).accessibilityIdentifier("filer.smartFolder.delete")
            }
            .padding(.horizontal, 14)
            .frame(height: 36)
            .background(FilerTheme.pane)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("filer.smartFolder.band")
        }
    }
}

/// A Smart Folder being made or edited, as text the person types.
struct FilerSmartFolderDraft: Identifiable {
    var id = UUID()
    var existing: FilerSmartFolder?
    var title = ""
    var text = ""
    var docType = ""
    var vendor = ""
    var person = ""
    var ext = ""
    var dateFrom = ""
    var dateTo = ""
    var minAmount = ""
    var maxAmount = ""
    var folder = ""

    init(text: String = "", title: String = "") { self.text = text; self.title = title }

    init(_ folder: FilerSmartFolder) {
        existing = folder
        title = folder.title
        let q = folder.query
        text = q.text ?? ""; docType = q.docType ?? ""; vendor = q.vendor ?? ""; person = q.person ?? ""; ext = q.ext ?? ""
        dateFrom = q.dateFrom ?? ""; dateTo = q.dateTo ?? ""; self.folder = q.folder ?? ""
        minAmount = q.minAmount.map { String($0) } ?? ""; maxAmount = q.maxAmount.map { String($0) } ?? ""
    }

    /// The folder this draft makes, or why it cannot be made yet.
    func build(existingIDs: [String]) -> (folder: FilerSmartFolder?, problem: String?) {
        func clean(_ s: String, _ limit: Int) -> String? { let t = s.trimmingCharacters(in: .whitespacesAndNewlines); return t.isEmpty ? nil : String(t.prefix(limit)) }
        func number(_ s: String) -> Double?? {
            let t = s.trimmingCharacters(in: .whitespaces)
            if t.isEmpty { return .some(nil) }
            guard let v = Double(t), v.isFinite, abs(v) <= FilerSmartQuery.amountLimit else { return nil }
            return .some(v)
        }
        for (label, day) in [(LuskoToolWords.text("From"), dateFrom), (LuskoToolWords.text("To"), dateTo)] where !day.trimmingCharacters(in: .whitespaces).isEmpty && !FilerSmartFolders.isDay(day.trimmingCharacters(in: .whitespaces)) {
            return (nil, String(format: LuskoToolWords.text("%@ must be a day like 2026-03-31."), "\(label)"))
        }
        guard let lo = number(minAmount), let hi = number(maxAmount) else { return (nil, LuskoToolWords.text("An amount must be a number.")) }
        let query = FilerSmartQuery(text: clean(text, FilerSmartQuery.maxTextLength), docType: clean(docType, FilerSmartQuery.maxFieldLength), vendor: clean(vendor, FilerSmartQuery.maxFieldLength),
                                    person: clean(person, FilerSmartQuery.maxFieldLength), ext: clean(ext, 16), dateFrom: clean(dateFrom, 10), dateTo: clean(dateTo, 10),
                                    minAmount: lo, maxAmount: hi, folder: clean(folder, 1_000))
        if query.isEmpty { return (nil, LuskoToolWords.text("Say what to look for in at least one box.")) }
        let name = clean(title, 120) ?? clean(text, 120) ?? LuskoToolWords.text("Smart Folder")
        if let existing { return (FilerSmartFolder(id: existing.id, title: name, pinned: existing.pinned, query: query), nil) }
        return (FilerSmartFolder(id: FilerSmartFolders.uniqueID(existing: existingIDs), title: name, query: query), nil)
    }
}

struct FilerSmartFolderEditor: View {
    @State var draft: FilerSmartFolderDraft
    @ObservedObject var library: FilerLibraryModel
    @ObservedObject var service: FilerService
    @Binding var editing: FilerSmartFolderDraft?
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(draft.existing == nil ? LuskoToolWords.text("New Smart Folder") : LuskoToolWords.text("Edit Smart Folder")).font(.system(size: 15, weight: .semibold))
            Text(LuskoToolWords.text("A saved search. It only shows where your files are; nothing moves.")).font(.system(size: 12)).foregroundStyle(FilerTheme.t2)
            field(LuskoToolWords.text("Name"), $draft.title, "filer.smartFolder.name")
            field(LuskoToolWords.text("Words"), $draft.text, "filer.smartFolder.text")
            HStack { field(LuskoToolWords.text("Type"), $draft.docType, "filer.smartFolder.type"); field(LuskoToolWords.text("Extension"), $draft.ext, "filer.smartFolder.ext") }
            HStack { field(LuskoToolWords.text("Company"), $draft.vendor, "filer.smartFolder.vendor"); field(LuskoToolWords.text("Person"), $draft.person, "filer.smartFolder.person") }
            HStack { field(LuskoToolWords.text("From (2026-01-31)"), $draft.dateFrom, "filer.smartFolder.from"); field(LuskoToolWords.text("To"), $draft.dateTo, "filer.smartFolder.to") }
            HStack { field(LuskoToolWords.text("At least"), $draft.minAmount, "filer.smartFolder.min"); field(LuskoToolWords.text("At most"), $draft.maxAmount, "filer.smartFolder.max") }
            field(LuskoToolWords.text("Only in folder"), $draft.folder, "filer.smartFolder.folder")
            if let problem { Text(problem).font(.system(size: 12)).foregroundStyle(FilerTheme.warn).accessibilityIdentifier("filer.smartFolder.problem") }
            HStack {
                Spacer()
                Button(LuskoToolWords.text("Cancel")) { editing = nil }.buttonStyle(FilerPillButtonStyle()).keyboardShortcut(.cancelAction)
                Button(LuskoToolWords.text("Save")) { save() }.buttonStyle(FilerPillButtonStyle(prominent: true)).keyboardShortcut(.defaultAction).accessibilityIdentifier("filer.smartFolder.save")
            }
        }
        .padding(18)
        .frame(width: 460)
    }

    private func field(_ label: String, _ binding: Binding<String>, _ id: String) -> some View {
        TextField(label, text: binding).textFieldStyle(.roundedBorder).accessibilityLabel(label).accessibilityIdentifier(id)
    }

    private func save() {
        let built = draft.build(existingIDs: service.smartFolders.map(\.id))
        guard let folder = built.folder else { problem = built.problem; return }
        guard service.saveSmartFolder(folder) else { problem = String(format: LuskoToolWords.text("At most %@ Smart Folders can be saved."), "\(FilerSmartFolders.maxCount)"); return }
        editing = nil
        library.openSmartFolder(folder)
    }
}
