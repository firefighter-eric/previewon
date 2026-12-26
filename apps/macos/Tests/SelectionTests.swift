import AppKit
import PDFKit
import PreviewOnKernel
import Testing

@testable import MacWorkspace

@Test func thumbnailSelectionFollowsAnchorAndAlwaysHasFocus() {
    var selected = PageSelection(3)
    selected.click(1, modifiers: .shift)
    #expect(selected.indices == IndexSet([1, 2, 3]))
    selected.click(4, modifiers: .shift)
    #expect(selected.indices == IndexSet([3, 4]))
    selected.click(1, modifiers: .command)
    #expect(selected.focus == 1)
    selected.click(2, modifiers: [.command, .shift])
    #expect(selected.indices == IndexSet([1, 2, 3, 4]))
    selected.click(2, modifiers: .command)
    #expect(selected.focus == 3)
    #expect(selected.after(.duplicate)?.indices == IndexSet([5, 6, 7]))
    #expect(selected.after(.move(to: 0))?.focus == 1)
    selected.click(5, modifiers: [])
    selected.click(5, modifiers: .command)
    #expect(selected == PageSelection(5))
}

@Test @MainActor func selectedPagesMoveTogetherAndExportInDocumentOrder() throws {
    let source = try DocumentSource.decode(fixturePDF(6), id: 1, name: "Six.pdf")
    let book = try Book(sources: [source])
    func check(_ order: [Int], _ turns: [Int] = []) throws {
        #expect(book.plan.pages.map { $0.offset + 1 } == order)
        #expect(book.pdf.pageCount == order.count)
        for (i, n) in order.enumerated() {
            let page = try #require(book.pdf.page(at: i))
            #expect(page.string?.contains("page \(n)") == true)
            #expect(page.rotation == (turns.contains(i) ? 90 : 0))
        }
    }
    let indices = [0, 2, 5]
    _ = try book.apply(.batch(indices, .move(to: 0)), at: 0)
    try check([1, 3, 6, 2, 4, 5])
    _ = try book.apply(.undo, at: 0)
    try check([1, 2, 3, 4, 5, 6])
    _ = try book.apply(.batch(indices, .right), at: 2)
    _ = try book.apply(.batch(indices, .duplicate), at: 2)
    try check([1, 2, 3, 4, 5, 6, 1, 3, 6], [0, 2, 5, 6, 7, 8])
    _ = try book.apply(.batch(indices, .remove), at: 2)
    try check([2, 4, 5, 1, 3, 6], [3, 4, 5])
    _ = try book.apply(.undo, at: 0)
    try check([1, 2, 3, 4, 5, 6, 1, 3, 6], [0, 2, 5, 6, 7, 8])
    _ = try book.apply(.redo, at: 0)
    try check([2, 4, 5, 1, 3, 6], [3, 4, 5])
    let bytes = try Exporter.data(for: book.plan, output: .selectedPDF(indices))
    let doc = try #require(PDFDocument(data: bytes))
    #expect(doc.pageCount == 3)
    #expect(doc.page(at: 0)?.string?.contains("page 2") == true)
    #expect(doc.page(at: 1)?.string?.contains("page 5") == true)
    #expect(doc.page(at: 2)?.string?.contains("page 6") == true)
    #expect(doc.page(at: 2)?.rotation == 90)
    #expect(book.plan.snapshot.dirty)
    for selection in [[], [0, -1], [0, 6], [3, 2], [2, 2]] {
        #expect(throws: DocumentError.self) { try Exporter.data(for: book.plan, output: .selectedPDF(selection)) }
    }
    let blank = try DocumentSource.blank(id: 2, size: CGSize(width: 240, height: 400))
    _ = try book.insert([blank], at: 6)
    let copy = try #require(PDFDocument(data: Exporter.data(for: book.plan, output: .pdf)))
    #expect(copy.page(at: 6)?.bounds(for: .cropBox).size == CGSize(width: 240, height: 400))
    #expect(copy.page(at: 6)?.numberOfCharacters == 0)
    _ = try book.apply(.undo, at: 6)
    try check([2, 4, 5, 1, 3, 6], [3, 4, 5])
}
