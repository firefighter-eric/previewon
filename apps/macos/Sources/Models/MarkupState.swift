import AppKit
import PDFKit
import PreviewOnKernel

struct MarkupState: Equatable {
    enum Tool: Equatable {
        case pointer, select
        case draw(MarkKind)
    }
    var visible = false
    var tool: Tool = .pointer
    var selected: Int?
    var stroke: UInt32 = 0xe03c35
    var highlight: UInt32 = 0xffd42a
    var weight = 2.5
    var size = 18.0
    var textStyle = MarkKind.highlight
    var shape = MarkKind.rectangle

    func color(for kind: MarkKind) -> UInt32 { kind == .highlight ? highlight : stroke }

    var activeKind: MarkKind? {
        if case .draw(let kind) = tool { return kind }
        return nil
    }
}

struct TextDraft: Identifiable {
    let id = UUID()
    let pageID: UInt64
    let index: Int?
    var mark: Markup
}

extension Workspace {
    var selectedMark: Markup? {
        guard let index = markup.selected, let marks = current?.layer.marks, marks.indices.contains(index) else {
            return nil
        }
        return marks[index]
    }
    var newHighlights: Bool {
        current?.highlights.isEmpty == false
            || current?.layer.marks.contains(where: { $0.kind == .highlight }) == true
    }

    func toggleBookmark() {
        guard var style = current?.layer.style, canEdit else { return }
        style.bookmarked.toggle()
        apply(.style(style))
        if current?.layer.style == style { notify(style.bookmarked ? "书签已添加，导出后可在目录中查看" : "已移除书签") }
    }

    func toggleMarkup() {
        guard canEdit else { return }
        overview = false
        markup.visible.toggle()
        markup.tool = .pointer
        markup.selected = nil
        controller?.window?.makeFirstResponder(reader)
    }

    func chooseTool(_ tool: MarkupState.Tool) {
        if !markup.visible { toggleMarkup() }
        markup.tool = tool
        markup.selected = nil
        if tool != .pointer {
            reader.clearSelection()
            if searchVisible { closeSearch() }
        }
        controller?.window?.makeFirstResponder(reader)
    }

    func insertCentered(_ kind: MarkKind) {
        guard let record = current, let page = book?.pdf.page(at: index), kind != .ink, kind != .signature else {
            return
        }
        let space = MarkSpace(
            frame: reader.pageFrame(page), crop: record.crop, turns: page.rotation / 90, scale: reader.scaleFactor)
        let w = min(100 * space.scale, space.frame.width * 0.18)
        let h = min((kind.targetsText ? 8 : 48) * space.scale, space.frame.height * 0.14)
        let points =
            kind == .note || kind == .text
            ? [CGPoint(x: space.frame.midX - (kind == .note ? 0 : w), y: space.frame.midY)]
            : [
                CGPoint(x: space.frame.midX - w, y: space.frame.midY + h),
                CGPoint(x: space.frame.midX + w, y: space.frame.midY - h),
            ]
        guard
            let mark = space.drawing(
                kind, samples: points, color: markup.color(for: kind), weight: markup.weight, size: markup.size)
        else { return }
        if kind == .note || kind == .text { editText(mark) } else { commitMark(mark) }
    }

    func nudge(_ x: CGFloat, _ y: CGFloat) {
        guard let indexOfMark = markup.selected, let selectedMark, let record = current,
            let page = book?.pdf.page(at: index)
        else { return }
        let space = MarkSpace(
            frame: reader.pageFrame(page), crop: record.crop, turns: page.rotation / 90, scale: reader.scaleFactor)
        let start = CGPoint(x: space.frame.midX, y: space.frame.midY)
        let end = CGPoint(x: start.x + x * space.scale, y: start.y + y * space.scale)
        commitMark(space.moved(selectedMark, from: start, to: end), replacing: indexOfMark)
    }

    func selectMark(_ index: Int?) {
        markup.selected = index
        if let selectedMark {
            if selectedMark.kind == .highlight {
                markup.highlight = selectedMark.color
            } else {
                markup.stroke = selectedMark.color
            }
            markup.weight = selectedMark.weight
            markup.size = selectedMark.size
        }
        controller?.updateWindow()
    }

    func editText(_ mark: Markup, replacing index: Int? = nil) {
        guard let current else { return }
        textDraft = TextDraft(pageID: current.id, index: index, mark: mark)
    }

    func saveText(_ draft: TextDraft) {
        guard current?.id == draft.pageID else { return }
        textDraft = nil
        commitMark(draft.mark, replacing: draft.index)
    }

    func commitMark(_ mark: Markup, replacing old: Int? = nil) {
        guard let current else { return }
        let position = old ?? current.layer.marks.count
        guard old == nil || current.layer.marks.indices.contains(position) else { return }
        let before = revision
        apply(.marks(first: position, remove: old == nil ? 0 : 1, insert: [mark]))
        guard before != revision else { return }
        if old != nil || mark.kind != .ink {
            markup.tool = .select
            selectMark(position)
        }
        controller?.window?.makeFirstResponder(reader)
    }

    func removeMark() {
        guard let position = markup.selected, selectedMark != nil else { return }
        apply(.marks(first: position, remove: 1, insert: []))
    }

    func updateMarkStyle(color: UInt32? = nil, weight: Double? = nil, size: Double? = nil) {
        if let color {
            let kind = selectedMark?.kind ?? markup.activeKind
            if kind == .highlight { markup.highlight = color } else { markup.stroke = color }
        }
        if let weight { markup.weight = weight }
        if let size { markup.size = size }
        guard let index = markup.selected, var value = selectedMark else { return }
        if let color { value.color = color }
        if let weight { value.weight = weight }
        if let size { value.size = size }
        commitMark(value, replacing: index)
    }

    func clearAddedHighlights() {
        guard let page = current else { return }
        let old = page.layer.marks
        if old.contains(where: { $0.kind == .highlight }) {
            apply(.marks(first: 0, remove: old.count, insert: old.filter { $0.kind != .highlight }))
        } else if !page.highlights.isEmpty {
            apply(.clearHighlights)
        }
    }

    func markText(_ kind: MarkKind, color: UInt32? = nil, allowDrawing: Bool = false) {
        guard canEdit, kind.targetsText else { return }
        markup.textStyle = kind
        if let color {
            if kind == .highlight { markup.highlight = color } else { markup.stroke = color }
        }
        guard let selected = reader.currentSelection, let page = book?.pdf.page(at: index),
            let record = current, selected.pages.count == 1, selected.pages.first === page
        else {
            if allowDrawing { chooseTool(.draw(kind)) } else { notify("请先在当前页选择文字") }
            return
        }
        let box = page.bounds(for: .cropBox)
        let marks = selected.selectionsByLine().compactMap { selection -> Markup? in
            let rect = selection.bounds(for: page).intersection(box)
            guard !rect.isEmpty else { return nil }
            return Markup(
                kind: kind, bounds: rect.normalized(in: box).expanded(in: record.crop),
                color: markup.color(for: kind), weight: markup.weight)
        }
        guard !marks.isEmpty else { return }
        apply(.marks(first: record.layer.marks.count, remove: 0, insert: marks))
        if markup.visible { markup.tool = .pointer }
    }
}
