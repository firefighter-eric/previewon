import AppKit
import Foundation
import ImageIO
import PDFKit
import PreviewOnKernel
import Testing
import UniformTypeIdentifiers

@testable import MacWorkspace

func fixturePDF(_ count: Int = 4) throws -> Data {
    let out = NSMutableData()
    var box = CGRect(x: 0, y: 0, width: 400, height: 240)
    let consumer = try #require(CGDataConsumer(data: out))
    let context = try #require(CGContext(consumer: consumer, mediaBox: &box, nil))
    for n in 1...count {
        context.beginPDFPage(nil)
        context.setFillColor(red: 0.1, green: 0.45, blue: 0.65, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 30, height: 30))
        let text = NSAttributedString(
            string: "PreviewOn test page \(n)",
            attributes: [
                .font: CTFontCreateWithName("Helvetica" as CFString, 20, nil)
            ])
        context.textPosition = CGPoint(x: 60, y: 130)
        CTLineDraw(CTLineCreateWithAttributedString(text), context)
        context.endPDFPage()
    }
    context.closePDF()
    return out as Data
}

func fixturePNG() throws -> Data {
    let context = try #require(
        CGContext(
            data: nil, width: 120, height: 80, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 60, height: 80))
    let image = try #require(context.makeImage())
    let data = NSMutableData()
    let dest = try #require(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(dest, image, nil)
    try #require(CGImageDestinationFinalize(dest))
    return data as Data
}

@Test @MainActor func mixedDocumentRoundTrip() throws {
    let source = try DocumentSource.decode(fixturePDF(), id: 1, name: "Book.pdf")
    let book = try Book(sources: [source])
    let inserted = try DocumentSource.decode(fixturePNG(), id: 2, name: "Photo.png")
    _ = try book.apply(.right, at: 2)
    _ = try book.apply(.move(to: 0), at: 2)
    _ = try book.insert([inserted], at: 1)
    _ = try book.apply(.undo, at: 0)
    #expect(book.pdf.pageCount == 4)
    #expect(book.pdf.page(at: 0)?.string?.contains("page 3") == true)
    _ = try book.apply(.redo, at: 0)
    let crop = CGRect(x: 0.1, y: 0.2, width: 0.7, height: 0.65)
    _ = try book.apply(.crop(crop), at: 0)
    _ = try book.apply(.highlight([CGRect(x: 0.15, y: 0.53, width: 0.48, height: 0.09)]), at: 0)
    let out = try Exporter.data(for: book.plan, output: .pdf)
    let reloaded = try #require(PDFDocument(data: out))
    let first = try #require(reloaded.page(at: 0))
    #expect(reloaded.pageCount == 5)
    #expect(first.string?.contains("page 3") == true)
    #expect(first.rotation == 90)
    #expect(first.bounds(for: .cropBox) == CGRect(x: 40, y: 48, width: 280, height: 156))
    #expect(first.annotations.count == 1)
    #expect(reloaded.page(at: 1)?.bounds(for: .cropBox).size == CGSize(width: 120, height: 80))
    #expect(reloaded.page(at: 2)?.string?.contains("page 1") == true)
    #expect(try PDFDocument(data: Exporter.data(for: book.plan, output: .pagePDF(0)))?.pageCount == 1)
    let png = try Exporter.data(for: book.plan, output: .png(1))
    let pngSource = try #require(CGImageSourceCreateWithData(png as CFData, nil))
    #expect(CGImageSourceCreateImageAtIndex(pngSource, 0, nil)?.width == 120)
    let jpg = try Exporter.data(for: book.plan, output: .jpeg(0))
    let jpgSource = try #require(CGImageSourceCreateWithData(jpg as CFData, nil))
    #expect(CGImageSourceCreateImageAtIndex(jpgSource, 0, nil)?.width == 312)
}

@Test @MainActor func originalProtectionAndAliases() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let input = dir.appendingPathComponent("a.pdf")
    let alias = dir.appendingPathComponent("alias.pdf")
    let link = dir.appendingPathComponent("hard.pdf")
    let result = dir.appendingPathComponent("output.pdf")
    let bytes = try fixturePDF()
    try bytes.write(to: input)
    try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: input)
    try FileManager.default.linkItem(at: input, to: link)
    let book = try Book(sources: DocumentSource.load([input], startingAt: 1))
    _ = try book.apply(.remove, at: 0)
    for url in [input, alias, link] {
        #expect(throws: DocumentError.self) {
            try Exporter.write(book.plan, output: .pdf, to: url, originals: book.originals)
        }
    }
    let size = try Exporter.write(book.plan, output: .pdf, to: result, originals: book.originals)
    #expect(size > 0)
    #expect(PDFDocument(url: result)?.pageCount == 3)
    #expect(try Data(contentsOf: input) == bytes)
}

@Test @MainActor func protectedDocumentsAndText() throws {
    let bytes = try fixturePDF()
    let doc = try #require(PDFDocument(data: bytes))
    let annotation = PDFAnnotation(
        bounds: CGRect(x: 0, y: 0, width: 30, height: 20),
        forType: .widget, withProperties: nil)
    annotation.widgetFieldType = .text
    annotation.fieldName = "Name"
    doc.page(at: 0)?.addAnnotation(annotation)
    let form = try DocumentSource.decode(#require(doc.dataRepresentation()), id: 1, name: "Form.pdf")
    #expect(form.restriction == .forms)
    let book = try Book(sources: [form])
    #expect(book.plan.snapshot.readOnly)
    let field = try #require(book.pdf.page(at: 0)?.annotations.first)
    #expect(field.isReadOnly)
    #expect(throws: KernelError(-9)) { try book.apply(.right, at: 1) }
    #expect(throws: DocumentError.self) { try Exporter.data(for: book.plan, output: .pdf) }
    let plain = try Book(sources: [DocumentSource.decode(bytes, id: 1, name: "Plain.pdf")])
    #expect(try Exporter.data(for: plain.plan, output: .pdf) == bytes)
    let text = try TextRecognition.read(plain.plan, index: 3, forceOCR: false)
    #expect(text.body.contains("page 4"))
    let line = try #require(text.lines.first { $0.text.contains("page 4") })
    #expect(line.bounds.contains(CGPoint(x: 80, y: 135)))
    #expect(throws: DocumentError.self) { try DocumentSource.decode(Data([1, 2, 3]), id: 3, name: "broken.pdf") }
}

@Test @MainActor func scanRecognitionLocatesTextAndExportsOnlyApprovedMarks() throws {
    let source = try DocumentSource.decode(fixturePDF(1), id: 1, name: "Typeset.pdf")
    let typeset = try Book(sources: [source])
    let png = try Exporter.data(for: typeset.plan, output: .png(0, longEdge: 1200))
    let scan = try Book(sources: [DocumentSource.decode(png, id: 1, name: "Scan.png")])
    let result = try TextRecognition.read(scan.plan, index: 0, forceOCR: false)
    #expect(result.method == "本机 OCR")
    let line = try #require(result.lines.first { $0.text.lowercased().contains("test") })
    #expect(line.bounds.contains(CGPoint(x: 240, y: 405)))
    #expect(!scan.plan.snapshot.dirty)
    #expect(scan.pdf.page(at: 0)?.annotations.isEmpty == true)
    let box = try #require(scan.pdf.page(at: 0)).bounds(for: .cropBox)
    _ = try scan.apply(.highlight([line.bounds.normalized(in: box)]), at: 0)
    let output = try Exporter.data(for: scan.plan, output: .pdf)
    let doc = try #require(PDFDocument(data: output))
    let page = try #require(doc.page(at: 0))
    #expect(page.annotations.count == 1)
    #expect(page.annotations.first?.bounds.contains(CGPoint(x: 240, y: 405)) == true)
    _ = try scan.apply(.undo, at: 0)
    #expect(!scan.plan.snapshot.dirty)
    #expect(scan.pdf.page(at: 0)?.annotations.isEmpty == true)
}

@Test @MainActor func livePageTreeMatchesKernelAfterHistoryReplay() throws {
    let source = try DocumentSource.decode(fixturePDF(), id: 1, name: "Book.pdf")
    let book = try Book(sources: [source])
    let extra = try DocumentSource.decode(fixturePDF(3), id: 2, name: "Part.pdf")
    _ = try book.insert([extra], at: 2)
    _ = try book.apply(.left, at: 6)
    _ = try book.apply(.move(to: 0), at: 6)
    _ = try book.apply(.remove, at: 1)
    _ = try book.apply(.duplicate, at: 4)
    _ = try book.apply(.remove, at: 6)
    _ = try book.apply(.move(to: 5), at: 0)
    func check() throws {
        #expect(book.pdf.pageCount == book.plan.pages.count)
        for (i, expected) in book.plan.pages.enumerated() {
            let actual = try #require(book.pdf.page(at: i))
            #expect(actual.rotation == expected.turns * 90)
            #expect(actual.string?.contains("page \(expected.offset + 1)") == true)
        }
    }
    try check()
    while book.plan.snapshot.canUndo {
        _ = try book.apply(.undo, at: 0)
        try check()
    }
    while book.plan.snapshot.canRedo {
        _ = try book.apply(.redo, at: 0)
        try check()
    }
    #expect(try SearchState.find("previewon", in: book.plan, limit: 100).count == book.plan.pages.count)
}

@Test @MainActor func exportReviewIsScopedToDocumentAndRevision() throws {
    let source = try DocumentSource.decode(fixturePDF(2), id: 1, name: "a.pdf")
    let book = try Book(sources: [source])
    let other = try Book(sources: [DocumentSource.decode(fixturePDF(1), id: 1, name: "b.pdf")])
    _ = try book.apply(.duplicate, at: 0)
    _ = try other.apply(.right, at: 0)
    let report = try ExportReview.prepare(book.plan)
    #expect(report.repeated.count == 1)
    #expect(report.repeated.first?.first == 0 && report.repeated.first?.again == 1)
    #expect(report.revision == other.plan.snapshot.revision)
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
    defer { try? FileManager.default.removeItem(at: url) }
    _ = try Exporter.write(book.plan, output: .pdf, to: url, originals: [], review: report)
    #expect(try Data(contentsOf: url) == report.cached)
    _ = try Exporter.write(other.plan, output: .pdf, to: url, originals: [], review: report)
    #expect(PDFDocument(url: url)?.pageCount == 1)
    _ = try book.apply(.undo, at: 1)
    _ = try Exporter.write(book.plan, output: .pdf, to: url, originals: [], review: report)
    #expect(PDFDocument(url: url)?.pageCount == 2)
    _ = try book.apply(.crop(CGRect(x: 0.2, y: 0.1, width: 0.7, height: 0.8)), at: 1)
    let updated = try ExportReview.prepare(book.plan)
    #expect(updated.cropped == [1])
    #expect(updated.repeated.isEmpty)
}

@Test @MainActor func repeatedFilesUseInputBytesAndPageOffset() throws {
    let pdf = try fixturePDF(2)
    var changed = pdf
    // Keep name, length and page count equal, but change the PDF version.
    changed[7] = pdf[7] == 52 ? 53 : 52
    let png = try fixturePNG()
    let inputs = [
        try DocumentSource.decode(pdf, id: 1, name: "a.pdf"),
        try DocumentSource.decode(changed, id: 2, name: "a.pdf"),
        try DocumentSource.decode(png, id: 3, name: "photo.png"),
    ]
    let book = try Book(sources: inputs)
    let extra = [
        try DocumentSource.decode(pdf, id: 4, name: "renamed.pdf"),
        try DocumentSource.decode(png, id: 5, name: "another.png"),
    ]
    _ = try book.insert(extra, at: 5)
    _ = try book.apply(.right, at: 6)
    let report = try ExportReview.prepare(book.plan)
    #expect(report.repeated.map(\.first) == [0, 1, 4])
    #expect(report.repeated.map(\.again) == [5, 6, 7])
    _ = try book.apply(.undo, at: 0)
    _ = try book.apply(.undo, at: 0)
    #expect(try ExportReview.prepare(book.plan).repeated.isEmpty)
}
