import CoreGraphics
import Foundation
import PreviewOnKernel
import Testing

@Test func portableEditTraceMatchesSwiftBinding() throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let trace = try String(
        contentsOf: root.appendingPathComponent("tests/contracts/page-edits.tsv"), encoding: .utf8)
    let doc = try Kernel(sources: [Source(id: 1, count: 4)])
    for line in trace.split(separator: "\n") where !line.hasPrefix("#") {
        let fields = line.split(separator: "\t")
        try #require(fields.count == 7)
        let at = try #require(Int(fields[1]))
        let to = try #require(Int(fields[2]))
        let actions: [Substring: Edit] = [
            "right": .right, "left": .left, "move": .move(to: to), "remove": .remove,
            "duplicate": .duplicate, "undo": .undo, "redo": .redo,
        ]
        let action = try #require(actions[fields[0]])
        let focus = try doc.apply(action, at: at)
        let snapshot = try doc.snapshot()
        #expect(String(focus) == fields[3])
        #expect(String(snapshot.revision) == fields[4])
        #expect(snapshot.pages.map { String($0.id) }.joined(separator: ",") == fields[5])
        #expect(snapshot.pages.map { String($0.turns) }.joined(separator: ",") == fields[6])
    }
}

@Test func swiftBindingOwnsTheRustSession() throws {
    let doc = try Kernel(sources: [Source(id: 1, count: 4)])
    try doc.apply(.right, at: 2)
    try doc.apply(.move(to: 0), at: 2)
    try doc.apply(.insert([Source(id: 2, count: 1)]), at: 1)
    try doc.apply(.undo, at: 1)
    let snapshot = try doc.snapshot()
    #expect(snapshot.pages.map(\.id) == [3, 1, 2, 4])
    #expect(snapshot.pages.first?.turns == 1)
    #expect(snapshot.canRedo && snapshot.canUndo && snapshot.dirty)
    #expect(doc.retainsSource(2))
    try doc.markSaved(revision: snapshot.revision)
    try doc.apply(.highlight([Page.full]), at: 1)
    #expect(try doc.snapshot().pages[1].highlights == [Page.full])
    #expect(!doc.retainsSource(2))
    #expect(throws: KernelError(-11)) { try doc.markSaved(revision: snapshot.revision) }
    #expect(throws: KernelError(-5)) { try doc.apply(.duplicate, at: -1) }
    try doc.apply(.undo, at: 1)
    #expect(try !doc.snapshot().dirty)
}
