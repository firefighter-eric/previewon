import AppKit
import PDFKit
import PreviewOnKernel

extension CGRect {
    func normalized(in box: CGRect) -> CGRect {
        CGRect(
            x: (minX - box.minX) / box.width, y: (minY - box.minY) / box.height,
            width: width / box.width, height: height / box.height)
    }

    func expanded(in box: CGRect) -> CGRect {
        CGRect(
            x: box.minX + minX * box.width, y: box.minY + minY * box.height,
            width: width * box.width, height: height * box.height)
    }
}

/// Value snapshot for rendering, export and recognition. Never share a live
/// PDFDocument between threads.
struct Composition: Sendable {
    let sessionID: UUID
    let sources: [UInt64: DocumentSource]
    let snapshot: Snapshot

    var pages: [Page] { snapshot.pages }
    var singleOriginal: DocumentSource? {
        guard let id = pages.first?.source, let source = sources[id], source.count == pages.count,
            pages.enumerated().allSatisfy({ i, page in
                page.source == id && page.offset == i && page.turns == 0
                    && page.crop == Page.full && page.highlights.isEmpty && page.layer.style == PageStyle()
                    && page.layer.marks.isEmpty
            })
        else { return nil }
        return source
    }

    func opened(_ id: UInt64) throws -> PDFDocument {
        guard let source = sources[id], let doc = PDFDocument(data: source.data),
            !doc.isLocked, doc.pageCount == source.count
        else { throw DocumentError.invalidPage }
        return doc
    }

    func document() throws -> PDFDocument {
        // Keep PDFKit lazy for the overwhelmingly common single-file open.
        if let original = singleOriginal {
            let doc = try opened(original.id)
            // A field should never appear editable when its value cannot
            // be saved. Only change the in-memory view of restricted inputs.
            if snapshot.readOnly {
                for i in 0..<doc.pageCount {
                    for annotation in doc.page(at: i)?.annotations ?? [] where annotation.type == "Widget" {
                        annotation.isReadOnly = true
                    }
                }
            }
            return doc
        }
        guard !snapshot.readOnly else { throw DocumentError.readOnly }
        return try selectedDocument(Array(pages.indices))
    }

    func selectedDocument(_ indices: [Int]) throws -> PDFDocument {
        guard !snapshot.readOnly else { throw DocumentError.readOnly }
        guard !indices.isEmpty, indices.allSatisfy(pages.indices.contains),
            zip(indices, indices.dropFirst()).allSatisfy({ $0 < $1 })
        else { throw DocumentError.invalidPage }
        let result = PDFDocument()
        var documents: [UInt64: PDFDocument] = [:]
        for (index, position) in indices.enumerated() {
            let page = pages[position]
            try Task.checkCancellation()
            if documents[page.source] == nil { documents[page.source] = try opened(page.source) }
            guard let doc = documents[page.source] else { throw DocumentError.invalidPage }
            try autoreleasepool {
                let rendered = try Self.compose(page, from: doc, source: sources[page.source])
                result.insert(rendered, at: index)
            }
        }
        result.installOutline(try outline(indices, opened: documents))
        return result
    }

    static func compose(_ page: Page, from doc: PDFDocument, source: DocumentSource? = nil) throws -> PDFPage {
        guard let original = doc.page(at: page.offset) else { throw DocumentError.invalidPage }
        let copy: PDFPage
        if page.layer.style.hasImageEffects {
            guard let source else { throw DocumentError.invalidPage }
            copy = try source.adjusted(original, offset: page.offset, style: page.layer.style)
        } else if let cloned = original.copy() as? PDFPage {
            copy = cloned
        } else {
            throw DocumentError.invalidPage
        }
        let box = original.bounds(for: .cropBox)
        guard box.width > 0, box.height > 0, box.width.isFinite, box.height.isFinite else {
            throw DocumentError.invalidPage
        }
        if page.crop != Page.full {
            copy.setBounds(page.crop.expanded(in: box), for: .cropBox)
        }
        copy.rotation = (original.rotation + 90 * page.turns) % 360
        for rect in page.highlights {
            let mark = PDFAnnotation(bounds: rect.expanded(in: box), forType: .highlight, withProperties: nil)
            mark.color = NSColor(srgbRed: 1, green: 0.83, blue: 0.15, alpha: 0.55)
            copy.addAnnotation(mark)
        }
        for mark in page.layer.marks { copy.addAnnotation(mark.annotation(in: box)) }
        return copy
    }

    func individualPage(_ index: Int) throws -> PDFPage {
        guard pages.indices.contains(index) else { throw DocumentError.invalidPage }
        let page = pages[index]
        return try Self.compose(page, from: opened(page.source), source: sources[page.source])
    }
}
