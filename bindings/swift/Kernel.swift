import CPreviewOn
import CoreGraphics
import Foundation

public struct Source: Sendable {
    public let id: UInt64
    public let count: Int

    public init(id: UInt64, count: Int) {
        self.id = id
        self.count = count
    }
}

public struct Page: Identifiable, Equatable, Sendable {
    public let id: UInt64
    public let source: UInt64
    public let offset: Int
    public let turns: Int
    public let crop: CGRect
    public let highlights: [CGRect]
    public let layer: PageLayer

    public static let full = CGRect(x: 0, y: 0, width: 1, height: 1)
}

public struct Snapshot: Sendable {
    public let pages: [Page]
    public let revision: UInt64
    public let dirty: Bool
    public let readOnly: Bool
    public let canUndo: Bool
    public let canRedo: Bool
}

public enum PageAction: Sendable {
    case left, right, remove, duplicate
    case move(to: Int)
}

public enum Edit {
    case batch([Int], PageAction)
    case marks(first: Int, remove: Int, insert: [Markup])
    case style(PageStyle)
    case move(to: Int)
    case remove
    case duplicate
    case left
    case right
    case clearHighlights
    case undo
    case redo
    case crop(CGRect)
    case highlight([CGRect])
    case insert([Source])
}

public struct KernelError: Error, Equatable {
    public let code: Int32
    public init(_ code: Int32) { self.code = code }
}

extension CGRect {
    init(_ rect: PORect) {
        self.init(x: rect.x, y: rect.y, width: rect.width, height: rect.height)
    }
    var native: PORect {
        PORect(x: origin.x, y: origin.y, width: size.width, height: size.height)
    }
}

/// One owner per session. Do not share the handle across threads.
/// Immutable snapshots are Sendable and suitable for background export.
public final class Kernel {
    public static let maxPages = Int(po_max_pages())
    let handle: OpaquePointer
    private var visibleLayers: [UInt32: PageLayer] = [:]

    public init(sources: [Source], readOnly: Bool = false) throws {
        guard po_abi_version() == 1 else { throw KernelError(-99) }
        var session: OpaquePointer?
        let input = try Self.descriptors(sources)
        try check(po_create(input, UInt32(input.count), readOnly ? 1 : 0, &session))
        guard let session else { throw KernelError(-99) }
        handle = session
    }

    deinit { po_destroy(handle) }

    private static func descriptors(_ sources: [Source]) throws -> [POSource] {
        guard sources.count <= maxPages else { throw KernelError(-4) }
        return try sources.map {
            guard let count = UInt32(exactly: $0.count) else { throw KernelError(-4) }
            return POSource(id: $0.id, count: count)
        }
    }

    public func snapshot() throws -> Snapshot {
        var state = POState()
        try check(po_state(handle, &state))
        var pages = [POPage](repeating: POPage(), count: Int(state.count))
        try check(po_copy_pages(handle, &pages, state.count))
        var layers: [UInt32: PageLayer] = [:]
        let result = try pages.enumerated().map { index, page -> Page in
            var marks = [PORect](repeating: PORect(), count: Int(page.highlight_count))
            if !marks.isEmpty {
                try check(po_copy_highlights(handle, UInt32(index), &marks, page.highlight_count))
            }
            let version = page.layer_version
            let layer: PageLayer
            if version == 0 {
                layer = .empty
            } else {
                layer = try layers[version] ?? visibleLayers[version] ?? readLayer(version, at: UInt32(index))
                layers[version] = layer
            }
            return Page(
                id: page.id, source: page.source, offset: Int(page.offset),
                turns: Int(page.turns), crop: CGRect(page.crop), highlights: marks.map(CGRect.init), layer: layer)
        }
        visibleLayers = layers
        return Snapshot(
            pages: result, revision: state.revision, dirty: state.dirty != 0,
            readOnly: state.read_only != 0, canUndo: state.can_undo != 0, canRedo: state.can_redo != 0)
    }

    @discardableResult
    public func apply(_ edit: Edit, at index: Int) throws -> Int {
        guard let i = UInt32(exactly: index) else { throw KernelError(-5) }
        let action: Int
        var to: UInt32 = 0
        switch edit {
        case .marks(let first, let remove, let insert):
            return try splice(at: i, first: first, remove: remove, insert: insert)
        case .style(let style):
            var native = style.native
            return try check(po_set_style(handle, i, &native))
        case .batch(let positions, let operation):
            guard positions.count <= Self.maxPages else { throw KernelError(-4) }
            let input = try positions.map { value -> UInt32 in
                guard let page = UInt32(exactly: value) else { throw KernelError(-5) }
                return page
            }
            switch operation {
            case .remove: action = PO_REMOVE
            case .duplicate: action = PO_DUPLICATE
            case .left: action = PO_LEFT
            case .right: action = PO_RIGHT
            case .move(let target):
                guard let destination = UInt32(exactly: target) else { throw KernelError(-5) }
                to = destination
                action = PO_MOVE
            }
            return try check(po_edit_pages(handle, UInt32(action), input, UInt32(input.count), to))
        case .move(let destination):
            guard let target = UInt32(exactly: destination) else { throw KernelError(-5) }
            to = target
            action = PO_MOVE
        case .remove: action = PO_REMOVE
        case .duplicate: action = PO_DUPLICATE
        case .left: action = PO_LEFT
        case .right: action = PO_RIGHT
        case .clearHighlights: action = PO_CLEAR_MARKS
        case .undo: action = PO_UNDO
        case .redo: action = PO_REDO
        case .crop(let bounds):
            return try check(po_crop(handle, i, bounds.native))
        case .highlight(let rects):
            guard let count = UInt32(exactly: rects.count) else { throw KernelError(-4) }
            return try check(po_highlight(handle, i, rects.map(\.native), count))
        case .insert(let sources):
            let input = try Self.descriptors(sources)
            return try check(po_insert(handle, i, input, UInt32(input.count)))
        }
        return try check(po_edit(handle, UInt32(action), i, to))
    }

    public static func mapSelection(_ selection: CGRect, within crop: CGRect, turns: Int) throws -> CGRect {
        var out = PORect()
        try check(po_map_selection(crop.native, selection.native, UInt32(truncatingIfNeeded: turns), &out))
        return CGRect(out)
    }

    public func retainsSource(_ id: UInt64) -> Bool { po_retains_source(handle, id) != 0 }

    public func markSaved(revision: UInt64) throws {
        try check(po_mark_saved(handle, revision))
    }
}

@discardableResult
func check(_ result: Int32) throws -> Int {
    guard result >= 0 else { throw KernelError(result) }
    return Int(result)
}

extension Kernel {
    public struct Reuse: Sendable, Equatable {
        public let first: Int
        public let again: Int
    }

    public static func reusedPages(in snapshot: Snapshot, identities: [UInt64: UInt64] = [:]) throws -> [Reuse] {
        let refs = snapshot.pages.map {
            POPageRef(source: identities[$0.source] ?? $0.source, offset: UInt32($0.offset))
        }
        var items = [POReuse](repeating: POReuse(), count: refs.count)
        let capacity = UInt32(refs.count)
        let count = try check(po_review_pages(refs, capacity, &items, capacity))
        return items.prefix(count).map { Reuse(first: Int($0.first), again: Int($0.again)) }
    }
}
