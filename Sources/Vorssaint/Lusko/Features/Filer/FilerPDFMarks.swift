// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// What sits ON a PDF page rather than in its text (docs/lusko/WPN-FILER-REBUILD.md §0.9). TEST-LINKED: Foundation and PDFKit.
//
// `PDFPage.string` is the page's text layer. A filled-in form keeps its values in widgets on top of that layer, so a form with its printed labels reads as
// plenty of text and none of the answers. The same goes for a stamp, a note or a signature. Such a page is sent as a picture like a thin one, and its values
// are read here as well, so the one secrets check sees them as text before the picture may leave. A link is an annotation too, and says nothing the page
// does not, so it does not count.

import Foundation
import PDFKit

enum FilerPDFMarks {
    /// Annotations that add nothing to what the page shows.
    private static let plainTypes: Set<String> = ["Link", "Popup"]

    /// Form fields, stamps, notes, ink: anything on the page the text layer does not hold.
    static func holdsMarks(_ page: PDFPage) -> Bool {
        page.annotations.contains { !plainTypes.contains($0.type ?? "") }
    }

    /// The values a person put on the page, one line each: filled-in fields, ticked boxes and written notes.
    static func values(on page: PDFPage) -> [String] {
        page.annotations.compactMap { annotation -> String? in
            guard let type = annotation.type, !plainTypes.contains(type) else { return nil }
            let name = (annotation.fieldName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let value: String
            if type == "Widget" {
                if annotation.widgetFieldType == .button {
                    guard annotation.buttonWidgetState == .onState else { return nil }
                    value = annotation.buttonWidgetStateString.isEmpty ? "ticked" : annotation.buttonWidgetStateString
                } else {
                    value = annotation.widgetStringValue ?? ""
                }
            } else {
                value = annotation.contents ?? ""
            }
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            return name.isEmpty ? trimmed : "\(name): \(trimmed)"
        }
    }
}
