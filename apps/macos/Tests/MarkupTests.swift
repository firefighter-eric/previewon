import AppKit
import PDFKit
import PreviewOnKernel
import Testing

@testable import MacWorkspace

private func exampleMark(_ kind: MarkKind) -> Markup {
    let rect = CGRect(x: 0.15, y: 0.1, width: 0.7, height: 0.45)
    var mark = Markup(kind: kind, bounds: rect, color: 0xd42330, weight: 3, size: 15)
    switch kind {
    case .arrow, .line:
        mark.points = [CGPoint(x: 0.21, y: 0.17), CGPoint(x: 0.8, y: 0.49)]
    case .ink, .signature, .polygon:
        mark.points = [CGPoint(x: 0.24, y: 0.21), CGPoint(x: 0.75, y: 0.38), CGPoint(x: 0.54, y: 0.13)]
    case .text, .note:
        mark.text = "湖面与桨声\nPreviewOn"
    default: break
    }
    return mark
}

@Test @MainActor func portableMarkLayerCopiesPointersAndBranchesSafely() throws {
    let initial = MarkKind.allCases.map(exampleMark)
    let kernel = try Kernel(sources: [Source(id: 1, count: 1)])
    try kernel.apply(.marks(first: 0, remove: 0, insert: initial), at: 0)
    let first = try kernel.snapshot().pages[0].layer
    #expect(first.marks == initial)
    try kernel.apply(.duplicate, at: 0)
    var style = PageStyle()
    style.exposure = -0.2
    style.flipY = true
    style.bookmarked = true
    try kernel.apply(.style(style), at: 1)
    try kernel.apply(.marks(first: 1, remove: 1, insert: []), at: 1)
    let changed = try kernel.snapshot().pages
    #expect(changed[0].layer == first)
    #expect(changed[1].layer.style == style)
    #expect(changed[1].layer.marks[1] == initial[2])
    try kernel.apply(.undo, at: 1)
    #expect(try kernel.snapshot().pages[1].layer.marks == initial)
    try kernel.apply(.marks(first: 0, remove: initial.count, insert: []), at: 1)
    #expect(try kernel.snapshot().pages[1].layer.marks.isEmpty)
    #expect(try kernel.snapshot().pages[1].layer.version != changed[1].layer.version)
    #expect(throws: KernelError(-5)) { try kernel.apply(.marks(first: -1, remove: 0, insert: []), at: 0) }
    #expect(throws: KernelError(-10)) {
        try kernel.apply(
            .marks(
                first: 0, remove: 0,
                insert: [Markup(kind: .line, bounds: Page.full, color: 0)]), at: 0)
    }
}

@Test @MainActor func roundTripAnnotationsBookmarksAndRenderedPixels() throws {
    let blank = try DocumentSource.blank(id: 1, size: CGSize(width: 400, height: 240))
    let book = try Book(sources: [blank])
    let original = try Exporter.data(for: book.plan, output: .png(0, longEdge: 400))
    var style = PageStyle()
    style.bookmarked = true
    _ = try book.apply(.style(style), at: 0)
    for kind in MarkKind.allCases {
        let mark = exampleMark(kind)
        _ = try book.apply(.marks(first: 0, remove: book.plan.pages[0].layer.marks.count, insert: [mark]), at: 0)
        let page = try #require(book.pdf.page(at: 0))
        #expect(
            page.annotations.filter { $0.type != "Popup" }.count == 1,
            "\(kind): \(page.annotations.compactMap(\.type))")
        let bytes = try Exporter.data(for: book.plan, output: .pdf)
        let reopened = try #require(PDFDocument(data: bytes))
        #expect(reopened.outlineRoot?.child(at: 0)?.label == "书签 · 第 1 页")
        let saved = try #require(reopened.page(at: 0)?.annotations.first)
        #expect(saved.type == page.annotations.first?.type)
        if !mark.text.isEmpty { #expect(saved.contents == mark.text) }
        if kind == .ink || kind == .signature { #expect(saved.paths?.first?.elementCount == mark.points.count) }
        if kind == .arrow { #expect(saved.endLineStyle == .closedArrow) }
        if kind.targetsText { #expect(saved.quadrilateralPoints?.count == 4) }
        if kind != .note {
            let reloaded = try Book(sources: [DocumentSource.decode(bytes, id: 2, name: "check.pdf")])
            let image = try Exporter.data(for: reloaded.plan, output: .png(0, longEdge: 400))
            #expect(image != original, "PNG missing \(kind.title)")
            let png = try #require(CGImageSourceCreateWithData(image as CFData, nil))
            let cg = try #require(CGImageSourceCreateImageAtIndex(png, 0, nil))
            let rgba = try #require(
                CGContext(
                    data: nil, width: 400, height: 240, bitsPerComponent: 8, bytesPerRow: 1600,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            rgba.draw(cg, in: CGRect(x: 0, y: 0, width: 400, height: 240))
            let buffer = try #require(rgba.data?.assumingMemoryBound(to: UInt8.self))
            let count = stride(from: 0, to: 400 * 240 * 4, by: 4).filter { buffer[$0 + 3] > 0 }.count
            #expect(count > 20, "No visible pixels for \(kind.title)")
        }
    }
}

@Test func drawingSpaceMatchesRustForEveryRotationAndPartialCrop() throws {
    let crop = CGRect(x: 0.13, y: 0.2, width: 0.7, height: 0.65)
    let frame = CGRect(x: -65, y: 50, width: 600, height: 400)
    let start = CGPoint(x: 140, y: 154)
    let end = CGPoint(x: 463, y: 380)
    let rect = CGRect(x: start.x, y: start.y, width: end.x - start.x, height: end.y - start.y)
    let box = rect.normalized(in: frame)
    for turns in 0...3 {
        let space = MarkSpace(frame: frame, crop: crop, turns: turns, scale: 1.25)
        let actual = space.pageRect(rect)
        let expected = try Kernel.mapSelection(
            CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height),
            within: crop, turns: turns)
        #expect(abs(actual.minX - expected.minX) < 1e-10 && abs(actual.maxY - expected.maxY) < 1e-10)
        let drawn = space.viewRect(actual)
        #expect(abs(drawn.width - rect.width) < 1e-8 && abs(drawn.minY - rect.minY) < 1e-8)
        let kernel = try Kernel(sources: [Source(id: 1, count: 1)])
        for kind in MarkKind.allCases {
            var mark = try #require(
                space.drawing(kind, samples: [start, end], color: 0xffcc22, weight: 2, size: 15))
            if kind == .text || kind == .note { mark.text = "Hello" }
            let moved = space.moved(mark, from: start, to: CGPoint(x: 80, y: 20))
            try kernel.apply(.marks(first: 0, remove: 0, insert: [mark, moved]), at: 0)
        }
    }
}
