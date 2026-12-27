// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Converter's one window (files, what they become, Convert) and its one settings page. PDF pages are a board of their own
// in the same window (`LuskoConvertPagesView`). APP-ONLY.

import SwiftUI

extension LuskoConvertFeature: LuskoAppSurface, LuskoSettingsSurface {
    @MainActor
    static func appView() -> AnyView { AnyView(LuskoConvertView()) }

    @MainActor
    static func settingsView(instanceID: String) -> AnyView { AnyView(LuskoConvertSettingsPage()) }
}

struct LuskoConvertView: View {
    @ObservedObject private var service = LuskoConvertService.shared
    @ObservedObject private var desk = LuskoConvertPDFDesk.shared
    @ObservedObject private var l10n = L10n.shared
    @State private var targeted = false

    private var words: LuskoConvertStrings { LuskoConvertStrings(language: l10n.language) }

    /// What is on show: the half with something in it, or with both the one chosen last. Nil for an empty window.
    private var part: LuskoConvertPart? {
        switch (service.items.isEmpty, !desk.board.isInUse) {
        case (true, true): return nil
        case (false, true): return .files
        case (true, false): return .pages
        case (false, false): return service.part
        }
    }

    var body: some View {
        VStack(spacing: 12) {
            if !service.items.isEmpty, desk.board.isInUse {
                LuskoSegmented(options: [LuskoConvertPart.files, .pages], selection: $service.part, verticalPadding: 8) {
                    $0 == .files ? words.filesTab(service.items.count) : words.pagesTab(desk.board.cards.count)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let refusal = service.refusal { warning(refusal) }
            switch part {
            case nil: empty
            case .pages: LuskoConvertPagesView(words: words, targeted: $targeted)
            case .files:
                list
                if !service.hasFFmpeg { warning(words.noFFmpeg) }
                choices
                buttons
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 20)
        .padding(.top, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .dropDestination(for: URL.self) { urls, _ in
            service.add(urls)
            return true
        } isTargeted: { targeted = $0 }
        // A PDF is held whole in memory while its pages show.
        .onDisappear { desk.pictures.forget() }
    }

    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle")
            .font(.system(size: 12.5))
            .foregroundStyle(LuskoTheme.ink)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var empty: some View {
        let shape = RoundedRectangle(cornerRadius: LuskoTheme.cardRadius, style: .continuous)
        return VStack(spacing: 14) {
            Image(systemName: LuskoConvertFeature.descriptor.symbolName)
                .font(.system(size: 34))
                .foregroundStyle(targeted ? LuskoTheme.accentInk : LuskoTheme.ink2)
                .accessibilityHidden(true)
            VStack(spacing: 4) {
                Text(words.dropTitle).font(.system(size: 18, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
                Text(words.neverChanged).font(.system(size: 13)).foregroundStyle(LuskoTheme.ink2)
            }
            .multilineTextAlignment(.center)
            Button(desk.opening > 0 ? words.openingPDF : words.chooseFiles) { service.chooseFiles() }
                .buttonStyle(LuskoEditFileButtonStyle(kind: .primary, height: 44, fills: false, padding: 24))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(shape.fill(targeted ? LuskoTheme.accentSoft : LuskoTheme.surface))
        .overlay(shape.strokeBorder(targeted ? LuskoTheme.accent : LuskoTheme.line,
                                    style: StrokeStyle(lineWidth: targeted ? 2 : 1.5, dash: [7, 5])))
    }

    private var list: some View {
        let shape = RoundedRectangle(cornerRadius: LuskoTheme.cardRadius, style: .continuous)
        return ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(service.items) { item in
                    row(item)
                    Divider()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(shape.fill(targeted ? LuskoTheme.accentSoft : LuskoTheme.surface))
        .overlay(shape.strokeBorder(targeted ? LuskoTheme.accent : LuskoTheme.line, lineWidth: 1))
    }

    private func symbol(_ kind: LuskoConvertKind) -> String {
        switch kind {
        case .picture: return "photo"
        case .video: return "film"
        case .audio: return "waveform"
        }
    }

    private func row(_ item: LuskoConvertItem) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol(item.kind))
                .foregroundStyle(LuskoTheme.ink2)
                .frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.url.lastPathComponent)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(LuskoTheme.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(item.url.path)
                status(item)
            }
            Spacer(minLength: 0)
            if case .done(let output) = item.state {
                icon("magnifyingglass", words.showInFinder) { service.show(output.url) }
            }
            icon("xmark", words.remove) { service.remove(item.id) }.disabled(service.running)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private func icon(_ name: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: name) }
            .buttonStyle(LuskoEditFileButtonStyle(kind: .bare, height: 36, fills: false, padding: 10))
            .help(help)
            .accessibilityLabel(help)
    }

    @ViewBuilder
    private func status(_ item: LuskoConvertItem) -> some View {
        switch item.state {
        case .waiting: small(item.picture.map { words.expectation($0, expected($0)) } ?? words.waiting)
        case .working(let value):
            ProgressView(value: min(max(value, 0), 1))
                .frame(maxWidth: 260)
                .accessibilityLabel(words.working)
        case .done(let output):
            let size = ByteCountFormatter.string(fromByteCount: Int64(output.bytes), countStyle: .file)
            let folder = output.url.deletingLastPathComponent(), away = folder.path != item.url.deletingLastPathComponent().path
            let name = output.url.lastPathComponent + (away ? " " + words.inFolder(folder.lastPathComponent) : "")
            small(([name, size] + output.notes.map(words.note)).joined(separator: " · "))
        case .failed(let failure):
            Label(words.failure(failure), systemImage: "exclamationmark.triangle")
                .font(.system(size: 12))
                .foregroundStyle(LuskoTheme.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func expected(_ picture: LuskoConvertMedia.Picture) -> LuskoConvertExpectation? {
        let options = service.options
        return .video(picture, format: options.format(for: .video), limit: options.limit, resolution: options.resolution,
                      crop: options.crop)
    }

    private func small(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(LuskoTheme.ink2).fixedSize(horizontal: false, vertical: true)
    }

    // MARK: What comes out

    private func format(_ kind: LuskoConvertKind) -> Binding<LuskoConvertFormat> {
        Binding(get: { service.options.format(for: kind) }, set: { service.options.formats[kind] = $0 })
    }

    private var choices: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
            ForEach(service.kinds, id: \.self) { kind in
                GridRow {
                    Text(words.kind(kind))
                    Picker(words.kind(kind), selection: format(kind)) {
                        ForEach(LuskoConvertFormat.choices(for: kind), id: \.self) { Text(words.format($0, for: kind)).tag($0) }
                    }
                }
            }
            if service.options.format(for: .picture) == .pdf, service.items.filter({ $0.kind == .picture }).count > 1 {
                GridRow {
                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                    // The grid hides its pickers' labels; a tick box without its words says nothing.
                    HStack(spacing: 8) {
                        Toggle(words.onePDF, isOn: $service.options.onePDF)
                        Text(words.onePDF).accessibilityHidden(true)
                    }
                }
            }
            LuskoConvertSizeRows(words: words)
            if service.kinds.contains(.video), service.options.format(for: .video).output == .video { shapeRows }
            if service.options.limit != nil, losesNothing {
                GridRow {
                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                    small(words.limitLossless)
                }
            }
            GridRow {
                Text(words.saveTo)
                LuskoConvertPlacePicker(words: words)
            }
        }
        .luskoConvertChoices()
        .disabled(service.running)
    }

    /// The sizes below a video in the list, and the one picked even when none is that big.
    private var resolutions: [MediaResolution?] {
        let shapes = service.items.compactMap { $0.picture.map { service.options.crop.size(in: $0.size) } }
        return [nil] + MediaResolution.allCases.filter { size in
            size == service.options.resolution || shapes.isEmpty || shapes.contains(where: size.isBelow)
        }
    }

    @ViewBuilder
    private var shapeRows: some View {
        GridRow {
            Text(words.resolution)
            LuskoSegmented(options: resolutions, selection: $service.options.resolution, verticalPadding: 8) {
                $0?.name ?? (service.options.limit == nil ? words.currentSize : words.automatic)
            }
            .accessibilityLabel(words.resolution)
        }
        GridRow {
            Text(words.crop)
            LuskoSegmented(options: MediaCrop.allCases, selection: $service.options.crop, verticalPadding: 8) {
                words.cropName($0)
            }
            .accessibilityLabel(words.crop)
        }
    }

    private var losesNothing: Bool {
        service.kinds.contains { [.wav, .aiff, .flac].contains(service.options.format(for: $0)) }
    }

    private var buttons: some View {
        HStack(spacing: 10) {
            Button(words.addFiles) { service.chooseFiles() }
                .buttonStyle(LuskoEditFileButtonStyle(kind: .plain, height: 44, fills: false, padding: 18))
            Button(words.clear) { service.clear() }
                .buttonStyle(LuskoEditFileButtonStyle(kind: .bare, height: 44, fills: false, padding: 12))
                .disabled(service.running)
            Spacer(minLength: 0)
            if service.running {
                Button(words.cancel) { service.cancel() }
                    .buttonStyle(LuskoEditFileButtonStyle(kind: .strong, height: 44, fills: false, padding: 28))
                    .keyboardShortcut(.cancelAction)
            } else {
                Button(words.convert) { service.convert() }
                    .buttonStyle(LuskoEditFileButtonStyle(kind: .primary, height: 44, fills: false, padding: 28))
                    .keyboardShortcut(.defaultAction)
                    .disabled(service.items.allSatisfy(\.isDone))
            }
        }
    }
}

/// "Fit under", for files and for pages: one limit, remembered. Two rows of the grid they are in.
struct LuskoConvertSizeRows: View {
    let words: LuskoConvertStrings
    @ObservedObject private var service = LuskoConvertService.shared
    @State private var custom = false
    @State private var typed = ""
    @FocusState private var typing: Bool

    var body: some View {
        GridRow {
            Text(words.sizeLimit)
            HStack(spacing: 8) {
                Picker(words.sizeLimit, selection: choice) {
                    Text(words.anySize).tag(0.0)
                    ForEach(LuskoConvertLimit.presets, id: \.self) { Text("\(Int($0)) \(words.megabytes)").tag($0) }
                    Text(words.customSize).tag(-1.0)
                }
                if showsCustom {
                    TextField(words.megabytes, text: $typed, prompt: Text(verbatim: ""))
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel("\(words.sizeLimit), \(words.megabytes)")
                        .frame(width: 80)
                        .focused($typing)
                        .onChange(of: typing) { service.isTypingSize = $1 }
                        // Just asked for, so ready to type in.
                        .onAppear { if custom { DispatchQueue.main.async { typing = true } } }
                        .onDisappear { service.isTypingSize = false }
                        .onChange(of: typed) { _, value in
                            service.options.megabytes = LuskoConvertLimit.megabytes(typed: value) ?? 0
                        }
                    Text(words.megabytes)
                }
            }
            .onAppear {
                let size = service.options.megabytes
                if size > 0, !LuskoConvertLimit.presets.contains(size) { typed = String(format: "%g", size) }
            }
        }
        if showsCustom, !typed.isEmpty, LuskoConvertLimit.megabytes(typed: typed) == nil {
            GridRow {
                Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                Text(words.notASize).font(.system(size: 12)).foregroundStyle(LuskoTheme.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var showsCustom: Bool {
        custom || (service.options.megabytes > 0 && !LuskoConvertLimit.presets.contains(service.options.megabytes))
    }

    private var choice: Binding<Double> {
        Binding(get: { showsCustom ? -1 : service.options.megabytes }, set: { value in
            custom = value < 0
            // Another size starts from the one that holds now, so the field never shows less than what is asked.
            typed = custom && service.options.megabytes > 0 ? String(format: "%g", service.options.megabytes) : ""
            if !custom { service.options.megabytes = value }
        })
    }
}

extension View {
    /// The look of the rows under the files or the pages.
    func luskoConvertChoices() -> some View {
        labelsHidden()
            .controlSize(.large)
            .font(.system(size: 13))
            .foregroundStyle(LuskoTheme.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Beside the original, or the one folder. The window and the settings page share it.
struct LuskoConvertPlacePicker: View {
    @ObservedObject private var service = LuskoConvertService.shared
    let words: LuskoConvertStrings

    private var place: Binding<LuskoEditFilePlace> {
        Binding(get: { service.options.place }, set: { place in
            if place == .folder, service.options.folder.isEmpty { service.chooseFolder() } else { service.options.place = place }
        })
    }

    var body: some View {
        HStack(spacing: 8) {
            Picker(words.saveTo, selection: place) {
                Text(words.beside).tag(LuskoEditFilePlace.beside)
                Text(words.oneFolder).tag(LuskoEditFilePlace.folder)
            }
            .labelsHidden()
            if service.options.place == .folder {
                Text((service.options.folder as NSString).abbreviatingWithTildeInPath)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(LuskoTheme.ink2)
                    .help(service.options.folder)
                Button(words.choose) { service.chooseFolder() }
            }
        }
    }
}

struct LuskoConvertSettingsPage: View {
    @ObservedObject private var l10n = L10n.shared

    private var words: LuskoConvertStrings { LuskoConvertStrings(language: l10n.language) }

    var body: some View {
        Form {
            Section {
                LabeledContent(words.saveTo) { LuskoConvertPlacePicker(words: words) }
            } header: {
                Text(words.copiesSection)
            } footer: {
                Text(words.copiesNote)
            }
        }
        .formStyle(.mixer)
    }
}
