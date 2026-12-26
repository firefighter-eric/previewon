import AppKit
import PDFKit
import PreviewOnKernel

enum SidebarMode: String, CaseIterable {
    case thumbnails = "缩略图"
    case outline = "目录"
    case bookmarks = "新增书签"
    case annotations = "高亮与备注"
    case results = "查找结果"

    var icon: String {
        switch self {
        case .thumbnails: "rectangle.grid.1x2"
        case .outline: "list.bullet.indent"
        case .bookmarks: "bookmark"
        case .annotations: "highlighter"
        case .results: "magnifyingglass"
        }
    }
}

/// A jump points at a stable page identity, even if pages are moved later.
struct ReadingHistory {
    private(set) var past: [UInt64] = []
    private(set) var future: [UInt64] = []

    mutating func record(_ id: UInt64) {
        if past.last != id { past.append(id) }
        if past.count > 100 { past.removeFirst() }
        future.removeAll()
    }

    func destination(forward: Bool, current: UInt64, in pages: [Page]) -> Int? {
        let list = forward ? future : past
        guard !list.isEmpty else { return nil }
        for id in list.reversed() where id != current {
            if let index = pages.firstIndex(where: { $0.id == id }) { return index }
        }
        return nil
    }

    mutating func travel(forward: Bool, current: UInt64, in pages: [Page]) -> Int? {
        guard let target = destination(forward: forward, current: current, in: pages) else { return nil }
        let id = pages[target].id
        if forward {
            while let previous = future.popLast(), previous != id {}
            past.append(current)
        } else {
            while let previous = past.popLast(), previous != id {}
            future.append(current)
        }
        return target
    }
}

extension Workspace {
    var previousPage: Int { facing ? (index / 2 - 1) * 2 : index - 1 }
    var nextPage: Int { facing ? (index / 2 + 1) * 2 : index + 1 }

    func travel(forward: Bool) {
        guard let id = current?.id,
            let target = history.travel(forward: forward, current: id, in: pages)
        else { return }
        go(target, remember: false)
    }

    func toggleOverview() {
        cancelCrop()
        if searchVisible { closeSearch() }
        if markup.visible { toggleMarkup() }
        overview.toggle()
        controller?.window?.makeFirstResponder(reader)
    }

    func openPage(_ target: Int) {
        overview = false
        go(target)
        controller?.window?.makeFirstResponder(reader)
    }

    func revealSidebar(_ mode: SidebarMode) {
        if mode == .results {
            beginSearch()
            return
        }
        if searchVisible { closeSearch() }
        sidebarMode = mode
        sidebar = true
        overview = false
    }

    func zoomToText() {
        guard let page = book?.pdf.page(at: index), let selection = reader.currentSelection,
            selection.pages.contains(page)
        else { return }
        let rect = selection.bounds(for: page)
        let visible = reader.convert(rect, from: page)
        guard visible.width > 0, visible.height > 0 else { return }
        let ratio = min((reader.bounds.width - 40) / visible.width, (reader.bounds.height - 40) / visible.height)
        zoom(reader.scaleFactor * ratio)
        reader.go(to: rect, on: page)
    }
}
