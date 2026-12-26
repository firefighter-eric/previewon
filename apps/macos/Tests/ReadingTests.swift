import PDFKit
import PreviewOnKernel
import Testing

@testable import MacWorkspace

@Test @MainActor func originalOutlineFollowsPagesAndDropsExcludedDestinations() throws {
    let source = try #require(PDFDocument(data: fixturePDF(5)))
    let original = PDFDocument()
    for index in 0..<5 {
        original.insert(try #require(source.page(at: index)?.copy() as? PDFPage), at: index)
    }
    original.installOutline([
        DirectoryEntry(title: "第一节", page: 0),
        DirectoryEntry(title: "第一节说明", page: 1, depth: 1),
        DirectoryEntry(title: "第二节", page: 2),
        DirectoryEntry(title: "第三节", page: 4),
    ])
    let data = try #require(original.dataRepresentation())
    let book = try Book(sources: [DocumentSource.decode(data, id: 1, name: "Chapters.pdf")])
    _ = try book.apply(.move(to: 0), at: 2)
    let nodes = try book.plan.directory(.outline)
    #expect(nodes.map(\.page) == [1, 2, 0, 4])
    #expect(nodes.map(\.depth) == [0, 1, 0, 0])
    let subset = try Exporter.data(for: book.plan, output: .selectedPDF([0, 2, 3]))
    let reopened = try Book(sources: [DocumentSource.decode(subset, id: 2, name: "Cut.pdf")])
    let subsetNodes = try reopened.plan.directory(.outline)
    #expect(subsetNodes.map(\.title) == ["第一节说明", "第二节"])
    #expect(subsetNodes.map(\.depth) == [0, 0])
    #expect(subsetNodes.map(\.page) == [1, 0])
    _ = try book.apply(.highlight([CGRect(x: 0.16, y: 0.51, width: 0.36, height: 0.11)]), at: 2)
    let entries = try book.plan.directory(.annotations)
    #expect(entries.map(\.page) == [2])
    #expect(entries.first?.title.hasPrefix("高亮") == true)
}

@Test @MainActor func historyUsesStableIdentityAndSkipsRemovedPages() throws {
    let kernel = try Kernel(sources: [Source(id: 1, count: 6)])
    let original = try kernel.snapshot().pages
    var history = ReadingHistory()
    history.record(original[2].id)
    history.record(original[4].id)
    try kernel.apply(.move(to: 0), at: 2)
    try kernel.apply(.remove, at: 4)
    let pages = try kernel.snapshot().pages
    let current = pages[2].id
    #expect(history.travel(forward: false, current: current, in: pages) == 0)
    #expect(history.travel(forward: true, current: pages[0].id, in: pages) == 2)
    #expect(history.travel(forward: false, current: current, in: pages) == 0)
    history.record(pages[0].id)
    #expect(history.future.isEmpty)
}

@Test @MainActor func findIncludesContextAndRespectsWordAndCaseOptions() throws {
    let book = try Book(sources: [DocumentSource.decode(fixturePDF(), id: 1, name: "Document")])
    let plan = book.plan
    let ordinary = try SearchState.find("PREVIEW", in: plan, limit: 10)
    #expect(ordinary.count == 4)
    #expect(ordinary.first?.term == "Preview")
    #expect(ordinary.first?.after.contains("test page") == true)
    #expect(try SearchState.find("PREVIEW", in: plan, limit: 10, options: .init(exactCase: true)).isEmpty)
    #expect(try SearchState.find("Preview", in: plan, limit: 10, options: .init(wholeWords: true)).isEmpty)
    #expect(try SearchState.find("PreviewOn", in: plan, limit: 10, options: .init(wholeWords: true)).count == 4)
    let text = "👋🏽你好，一起去湖岸看风景！"
    let range = (text as NSString).range(of: "湖岸")
    let hit = Hit(page: 0, range: range, text: text as NSString, context: 8)
    #expect(hit.term == "湖岸" && !hit.before.contains("�"))
    #expect(hit.after.hasPrefix("看风景"))
}
