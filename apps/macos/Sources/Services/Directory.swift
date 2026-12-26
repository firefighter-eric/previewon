import PDFKit
import PreviewOnKernel

struct DirectoryEntry: Sendable {
    let title: String
    let page: Int
    var depth = 0
    var bounds: CGRect?
    var point: CGPoint?
}

extension Composition {
    /// Map local PDF destinations to their new page numbers. When a page is
    /// duplicated, the first remaining occurrence receives the outline entry.
    func outline(_ positions: [Int], opened documents: [UInt64: PDFDocument] = [:]) throws -> [DirectoryEntry] {
        var mapped = [UInt64: [Int: Int]]()
        var ordered: [UInt64] = []
        for (output, index) in positions.enumerated() {
            guard pages.indices.contains(index) else { throw DocumentError.invalidPage }
            let page = pages[index]
            if mapped[page.source] == nil { ordered.append(page.source) }
            if mapped[page.source]?[page.offset] == nil {
                mapped[page.source, default: [:]][page.offset] = output
            }
        }
        var entries: [DirectoryEntry] = []
        var budget = 20_000
        for id in ordered {
            try Task.checkCancellation()
            let document = try documents[id] ?? opened(id)
            guard let root = document.outlineRoot, let lookup = mapped[id] else { continue }
            func visit(_ node: PDFOutline, _ level: Int, _ nesting: Int) throws {
                guard nesting < 32 else { return }
                for n in 0..<node.numberOfChildren {
                    try Task.checkCancellation()
                    guard budget > 0 else { return }
                    budget -= 1
                    guard let child = node.child(at: n) else { continue }
                    var indent = level
                    if let destination = child.destination, let page = destination.page,
                        page.document === document, let index = lookup[document.index(for: page)]
                    {
                        let title = child.label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        let point = destination.point
                        entries.append(
                            DirectoryEntry(
                                title: title.isEmpty ? "第 \(index + 1) 页" : String(title.prefix(512)),
                                page: index, depth: level, point: point))
                        indent += 1
                    }
                    try visit(child, indent, nesting + 1)
                }
            }
            try visit(root, 0, 0)
        }
        entries.append(contentsOf: bookmarks(positions))
        return entries
    }

    private func bookmarks(_ positions: [Int]) -> [DirectoryEntry] {
        positions.enumerated().compactMap { output, index in
            guard pages[index].layer.style.bookmarked else { return nil }
            return DirectoryEntry(title: "书签 · 第 \(output+1) 页", page: output)
        }
    }

    func directory(_ mode: SidebarMode) throws -> [DirectoryEntry] {
        if mode == .bookmarks { return bookmarks(Array(pages.indices)) }
        if mode == .outline { return try outline(Array(pages.indices)) }
        guard mode == .annotations else { return [] }
        var result: [DirectoryEntry] = []
        var openedSources: [UInt64: PDFDocument] = [:]
        for (index, item) in pages.enumerated() {
            try Task.checkCancellation()
            if openedSources[item.source] == nil { openedSources[item.source] = try opened(item.source) }
            guard let document = openedSources[item.source] else { continue }
            try autoreleasepool {
                let page = try Self.compose(item, from: document, source: sources[item.source])
                for mark in page.annotations where result.count < 10_000 {
                    guard let type = mark.type, let name = Self.annotationNames[type], mark.shouldDisplay,
                        mark.bounds.intersects(page.bounds(for: .cropBox))
                    else { continue }
                    var summary = ""
                    if !snapshot.readOnly {
                        summary = mark.contents ?? ""
                        if summary.isEmpty && ["Highlight", "Underline", "StrikeOut"].contains(type) {
                            summary = page.selection(for: mark.bounds)?.string ?? ""
                        }
                    }
                    let title = summary.isEmpty ? name : name + " · " + String(summary.prefix(160))
                    result.append(DirectoryEntry(title: title, page: index, bounds: mark.bounds))
                }
            }
            if result.count >= 10_000 { break }
        }
        return result
    }

    private static let annotationNames = [
        "Highlight": "高亮", "Underline": "下划线", "StrikeOut": "删除线", "Text": "备注", "FreeText": "文字",
        "Circle": "椭圆", "Square": "矩形", "Ink": "手绘", "Line": "线段", "Stamp": "印章",
        "Polygon": "多边形", "PolyLine": "折线", "Squiggly": "波浪线", "Caret": "插入符号",
    ]
}

extension PDFDocument {
    func installOutline(_ items: [DirectoryEntry]) {
        guard !items.isEmpty else { return }
        let root = PDFOutline()
        var parents = [root]
        for entry in items {
            guard let page = page(at: entry.page) else { continue }
            while parents.count > entry.depth + 1 { parents.removeLast() }
            guard let parent = parents.last else { continue }
            let node = PDFOutline()
            node.label = entry.title
            let box = page.bounds(for: .cropBox)
            let point = entry.point ?? CGPoint(x: box.minX, y: box.maxY)
            node.destination = PDFDestination(page: page, at: point)
            parent.insertChild(node, at: parent.numberOfChildren)
            parents.append(node)
        }
        outlineRoot = root
    }
}
