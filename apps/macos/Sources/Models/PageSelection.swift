import AppKit
import PreviewOnKernel

/// Thumbnail selection is window state. Only a committed edit crosses the ABI.
struct PageSelection: Equatable {
    private(set) var indices: IndexSet
    private(set) var focus: Int
    private var anchor: Int

    init(_ index: Int = 0, indices: IndexSet = []) {
        self.indices = indices
        self.indices.insert(index)
        focus = index
        anchor = index
    }

    mutating func click(_ index: Int, modifiers: NSEvent.ModifierFlags) {
        if modifiers.contains(.shift) {
            let range = IndexSet(integersIn: min(anchor, index)...max(anchor, index))
            indices = modifiers.contains(.command) ? indices.union(range) : range
            focus = index
        } else if modifiers.contains(.command) {
            if indices.contains(index) {
                guard indices.count > 1 else { return }
                indices.remove(index)
                if focus == index {
                    focus = indices.integerGreaterThan(index) ?? indices.last ?? focus
                }
            } else {
                indices.insert(index)
                focus = index
            }
            anchor = focus
        } else {
            self = PageSelection(index)
        }
    }

    func after(_ action: PageAction) -> PageSelection? {
        let start: Int
        switch action {
        case .remove: return nil
        case .left, .right: return self
        case .duplicate: start = (indices.last ?? focus) + 1
        case .move(let target): start = target
        }
        let offset = indices.count(in: 0..<focus)
        return PageSelection(start + offset, indices: IndexSet(integersIn: start..<(start + indices.count)))
    }
}

extension Workspace {
    func selectPage(_ target: Int, modifiers: NSEvent.ModifierFlags = NSEvent.modifierFlags) {
        guard pages.indices.contains(target) else { return }
        var next = selection
        next.click(target, modifiers: modifiers)
        go(next.focus, selecting: next)
    }

    func selectAllPages() {
        guard !pages.isEmpty else { return }
        if !overview {
            sidebar = true
            sidebarMode = .thumbnails
        }
        selection = PageSelection(index, indices: IndexSet(integersIn: pages.indices))
        controller?.updateWindow()
    }

    func contextAction(_ command: Command, at target: Int) {
        if !selection.indices.contains(target) { go(target) }
        controller?.perform(command)
    }

    func movePage(from: Int, to: Int) {
        guard pages.indices.contains(from), pages.indices.contains(to), from != to else { return }
        let group = selection.indices.contains(from) ? selection : PageSelection(from)
        guard !group.indices.contains(to) else { return }
        // Land on the trailing edge when dragging down, leading edge when dragging up.
        let count = group.indices.count
        let destination = to > from ? max(0, to - count + 1) : min(to, pages.count - count)
        actOnSelection(.move(to: destination), group: group)
    }

    func actOnSelection(_ action: PageAction, group: PageSelection? = nil) {
        let active = group ?? selection
        let edit: Edit
        if active.indices.count > 1 {
            edit = .batch(Array(active.indices), action)
        } else {
            edit =
                switch action {
                case .left: .left
                case .right: .right
                case .duplicate: .duplicate
                case .remove: .remove
                case .move(let to): .move(to: to)
                }
        }
        apply(edit, at: active.focus, selecting: active.after(action))
    }

    func insertBlankPage() {
        guard canEdit, let book, let page = book.pdf.page(at: index) else { return }
        do {
            let layout = try RasterGeometry(page: page)
            let blank = try DocumentSource.blank(
                id: book.lastID + 1, size: CGSize(width: layout.width, height: layout.height))
            guard blank.data.count <= book.remainingBytes else { throw DocumentError.tooLarge }
            let focus = try book.insert([blank], at: (selection.indices.last ?? index) + 1)
            sidebarMode = .thumbnails
            sidebar = true
            syncReader(focus: focus)
        } catch { self.error = message(for: error) }
    }
}
