import Foundation
import PDFKit
import PreviewOnKernel

/// A window owns a single session. The PDF is a replaceable presentation of
/// a kernel snapshot, not an independent edit history.
@MainActor
final class Book {
    let kernel: Kernel
    private(set) var plan: Composition
    private(set) var pdf: PDFDocument
    private(set) var originals: [URL]
    private(set) var lastID: UInt64
    let baseName: String

    var remainingBytes: Int {
        DocumentSource.byteLimit - plan.sources.values.reduce(0) { $0 + $1.data.count }
    }

    init(sources: [DocumentSource]) throws {
        guard let first = sources.first, let last = sources.last else { throw DocumentError.empty }
        let restricted = sources.contains { $0.restriction != nil }
        guard !restricted || sources.count == 1 else { throw DocumentError.readOnly }
        kernel = try Kernel(sources: sources.map(\.descriptor), readOnly: restricted)
        plan = Composition(
            sessionID: UUID(), sources: Dictionary(uniqueKeysWithValues: sources.map { ($0.id, $0) }),
            snapshot: try kernel.snapshot())
        pdf = try plan.document()
        baseName = sources.count == 1 ? first.name : "合并文档"
        lastID = last.id
        originals = sources.compactMap(\.url)
    }

    func insert(_ files: [DocumentSource], at index: Int) throws -> Int {
        guard files.allSatisfy({ $0.restriction == nil }) else { throw DocumentError.readOnly }
        guard let last = files.last else { throw DocumentError.empty }
        let focus = try apply(.insert(files.map(\.descriptor)), at: index, adding: files)
        lastID = last.id
        originals.append(contentsOf: files.compactMap(\.url))
        return focus
    }

    func apply(_ edit: Edit, at index: Int, adding files: [DocumentSource] = []) throws -> Int {
        if case .style(let style) = edit, style.hasImageEffects {
            guard plan.pages.indices.contains(index), plan.sources[plan.pages[index].source]?.isImage == true
            else { throw DocumentError.unsupported }
        }
        let focus = try kernel.apply(edit, at: index)
        do {
            let state = try kernel.snapshot()
            var sources = plan.sources
            for source in files { sources[source.id] = source }
            sources = sources.filter { kernel.retainsSource($0.key) }
            let next = Composition(sessionID: plan.sessionID, sources: sources, snapshot: state)
            if state.revision != plan.snapshot.revision {
                try reconcile(next, focus: focus)
            }
            plan = next
            return focus
        } catch {
            // The viewer stays on the preceding snapshot on rendering failure.
            if case .undo = edit {
                _ = try? kernel.apply(.redo, at: 0)
            } else {
                _ = try? kernel.apply(.undo, at: 0)
            }
            throw error
        }
    }

    // Prepare every replacement before touching the live PDF. Grouped
    // insert/remove operations can span non-adjacent positions on replay.
    private func reconcile(_ next: Composition, focus: Int) throws {
        let before = plan.pages
        let after = next.pages
        if after.count < before.count {
            let retained = Set(after.map(\.id))
            for i in before.indices.reversed() where !retained.contains(before[i].id) {
                pdf.removePage(at: i)
            }
            return
        }
        if after.count == before.count, before.indices.contains(where: { before[$0].id != after[$0].id }) {
            try reorder(before: before, after: after, focus: focus)
            return
        }
        let replacing = after.count == before.count
        let added: [Int]
        if replacing {
            added = after.indices.filter { after[$0] != before[$0] }
        } else {
            let existing = Set(before.map(\.id))
            added = after.indices.filter { !existing.contains(after[$0].id) }
        }
        var documents: [UInt64: PDFDocument] = [:]
        let changes = try added.map { index -> (Int, PDFPage) in
            let item = after[index]
            if documents[item.source] == nil { documents[item.source] = try next.opened(item.source) }
            guard let doc = documents[item.source] else { throw DocumentError.invalidPage }
            return (index, try Composition.compose(item, from: doc, source: next.sources[item.source]))
        }
        for (i, page) in changes {
            if replacing { pdf.removePage(at: i) }
            pdf.insert(page, at: i)
        }
    }

    private func reorder(before: [Page], after: [Page], focus: Int) throws {
        guard let from = before.firstIndex(where: { $0.id == after[focus].id }) else {
            throw DocumentError.invalidPage
        }
        // Keep the common single-page move cheap, even across a very long book.
        if before.indices.allSatisfy({ i in
            if i == focus { return true }
            let old = i >= from && i < focus ? i + 1 : (i > focus && i <= from ? i - 1 : i)
            return before[old].id == after[i].id
        }) {
            guard let item = pdf.page(at: from) else { throw DocumentError.invalidPage }
            pdf.removePage(at: from)
            pdf.insert(item, at: focus)
            return
        }
        var order = before.map(\.id)
        var offsets = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
        guard after.allSatisfy({ offsets[$0.id] != nil }) else { throw DocumentError.invalidPage }
        for (i, item) in after.enumerated() where order[i] != item.id {
            guard let j = offsets[item.id] else { throw DocumentError.invalidPage }
            pdf.exchangePage(at: i, withPageAt: j)
            offsets[order[i]] = j
            offsets[item.id] = i
            order.swapAt(i, j)
        }
    }

    func saved(_ revision: UInt64) throws {
        try kernel.markSaved(revision: revision)
        plan = Composition(sessionID: plan.sessionID, sources: plan.sources, snapshot: try kernel.snapshot())
    }
}
