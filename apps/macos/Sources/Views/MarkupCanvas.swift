import AppKit
import PDFKit
import PreviewOnKernel
import SwiftUI

struct MarkupCanvas: NSViewRepresentable {
    @ObservedObject var model: Workspace

    func makeNSView(context: Context) -> DrawingSurface {
        let result = DrawingSurface()
        result.model = model
        return result
    }

    func updateNSView(_ view: DrawingSurface, context: Context) {
        view.refresh()
    }
}

/// Own the mouse sequence only while a drawing tool is active. Pointer mode
/// leaves native PDFKit text selection, links and scrolling untouched.
final class DrawingSurface: NSView {
    weak var model: Workspace?
    private var samples: [CGPoint] = []
    private var gestureSpace: MarkSpace?
    private var pageID: UInt64?
    private var original: Markup?
    private var resize = false
    private var preview: Markup?
    private var mode: MarkupState.Tool = .pointer
    private weak var clip: NSClipView?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override func resetCursorRects() {
        addCursorRect(bounds, cursor: mode == .select ? .arrow : .crosshair)
    }

    func refresh() {
        guard let model else { return }
        if mode != model.markup.tool || (pageID != nil && pageID != model.current?.id) {
            reset()
            mode = model.markup.tool
            window?.invalidateCursorRects(for: self)
        }
        let content = model.reader.documentView?.enclosingScrollView?.contentView
        if clip !== content {
            if let clip {
                NotificationCenter.default.removeObserver(
                    self, name: NSView.boundsDidChangeNotification, object: clip)
            }
            clip = content
            if let content {
                NotificationCenter.default.addObserver(
                    self, selector: #selector(moved), name: NSView.boundsDidChangeNotification, object: content)
            }
        }
        needsDisplay = true
    }

    @objc private func moved() { needsDisplay = true }

    private func reset() {
        preview = nil
        samples.removeAll(keepingCapacity: true)
        pageID = nil
        gestureSpace = nil
        original = nil
        resize = false
        needsDisplay = true
    }

    private func space() -> MarkSpace? {
        guard let model, let page = model.book?.pdf.page(at: model.index), let record = model.current else {
            return nil
        }
        let frame = model.reader.pageFrame(page)
        guard !frame.isEmpty, frame.width.isFinite, frame.height.isFinite else { return nil }
        return MarkSpace(
            frame: frame, crop: record.crop, turns: page.rotation / 90, scale: model.reader.scaleFactor)
    }

    override func scrollWheel(with event: NSEvent) {
        if gestureSpace == nil { model?.reader.scrollWheel(with: event) }
    }

    override func mouseDown(with event: NSEvent) {
        guard let model, model.canEdit else { return }
        reset()
        window?.makeFirstResponder(model.reader)
        let location = convert(event.locationInWindow, from: nil)
        let actualPoint = model.reader.convert(event.locationInWindow, from: nil)
        if let page = model.reader.page(for: actualPoint, nearest: false), let doc = model.book?.pdf,
            doc.index(for: page) != model.index
        {
            model.focusVisiblePage(doc.index(for: page))
        }
        guard let space = space(), let page = model.current, space.frame.contains(location) else {
            model.selectMark(nil)
            return
        }
        pageID = page.id
        gestureSpace = space
        samples = [location]
        if mode == .select {
            let marks = page.layer.marks
            if let mark = model.selectedMark, canResize(mark), grip(space.viewRect(mark.bounds)).contains(location)
            {
                resize = true
                original = mark
            } else {
                let selected = marks.indices.reversed().first {
                    space.viewRect(marks[$0].bounds).insetBy(dx: -3, dy: -3).contains(location)
                }
                model.selectMark(selected)
                original = model.selectedMark
                if event.clickCount > 1, let mark = original, mark.kind == .text || mark.kind == .note {
                    model.editText(mark, replacing: selected)
                    reset()
                }
            }
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let space = gestureSpace, let model, let anchor = samples.first else { return }
        let point = space.clamp(convert(event.locationInWindow, from: nil))
        if mode == .select, let original {
            if resize {
                let rect = space.viewRect(original.bounds)
                let size = CGSize(width: max(12, point.x - rect.minX), height: max(12, point.y - rect.minY))
                let box = space.pageRect(CGRect(origin: rect.origin, size: size))
                if !box.isEmpty { preview = original.fitted(to: box) }
            } else {
                preview = space.moved(original, from: anchor, to: point)
            }
        } else if case .draw(let kind) = mode {
            if kind == .ink || kind == .signature {
                if samples.count < 16_384, let last = samples.last,
                    hypot(point.x - last.x, point.y - last.y) >= 0.7
                {
                    samples.append(point)
                }
            } else {
                samples = [anchor, point]
            }
            preview = space.drawing(
                kind, samples: samples, color: model.markup.color(for: kind), weight: model.markup.weight,
                size: model.markup.size)
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        defer { reset() }
        guard let model, model.canEdit, let geometry = gestureSpace, model.current?.id == pageID,
            let currentSpace = space(), currentSpace == geometry
        else { return }
        if mode == .select {
            if let preview, let oldIndex = model.markup.selected, preview != original {
                model.commitMark(preview, replacing: oldIndex)
            }
            return
        }
        mouseDragged(with: event)
        guard let preview else { return }
        if preview.kind == .text || preview.kind == .note {
            model.editText(preview)
        } else {
            model.commitMark(preview)
        }
    }

    private func canResize(_ mark: Markup) -> Bool {
        !mark.kind.targetsText && mark.kind != .note
    }

    private func grip(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.maxX - 6, y: rect.maxY - 6, width: 12, height: 12)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let model, let space = space() else { return }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSBezierPath(rect: space.frame).addClip()
        if let mark = preview {
            paint(mark, in: space)
        }
        if mode == .select, let mark = preview ?? model.selectedMark {
            let rect = space.viewRect(mark.bounds)
            NSColor.controlAccentColor.setStroke()
            let path = NSBezierPath(rect: rect.insetBy(dx: -3, dy: -3))
            path.setLineDash([4, 3], count: 2, phase: 0)
            path.lineWidth = 1.5
            path.stroke()
            if canResize(mark) {
                let knob = NSBezierPath(ovalIn: grip(rect).insetBy(dx: 1, dy: 1))
                NSColor.white.setFill()
                knob.fill()
                knob.lineWidth = 1.5
                knob.stroke()
            }
        }
    }

    private func paint(_ mark: Markup, in space: MarkSpace) {
        let rect = space.viewRect(mark.bounds)
        let color = NSColor(rgb: mark.color)
        let path = NSBezierPath()
        path.lineWidth = max(1, mark.weight * space.scale)
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        color.setStroke()
        switch mark.kind {
        case .ellipse: path.appendOval(in: rect)
        case .highlight, .note:
            color.withAlphaComponent(0.48).setFill()
            NSBezierPath(rect: rect).fill()
            return
        case .underline, .strikeOut:
            let y = mark.kind == .underline ? rect.maxY - 1 : rect.midY
            path.move(to: CGPoint(x: rect.minX, y: y))
            path.line(to: CGPoint(x: rect.maxX, y: y))
        case .rectangle, .text: path.appendRect(rect)
        case .arrow, .line, .ink, .signature, .star, .polygon:
            let points =
                mark.kind == .star
                ? Markup.star(in: mark.bounds).map(space.viewPoint) : mark.points.map(space.viewPoint)
            if let first = points.first {
                path.move(to: first)
                for p in points.dropFirst() { path.line(to: p) }
                if mark.kind == .polygon || mark.kind == .star { path.close() }
                if mark.kind == .arrow, let last = points.last {
                    let angle = atan2(last.y - first.y, last.x - first.x)
                    for delta in [-0.45, 0.45] {
                        path.move(to: last)
                        path.line(
                            to: CGPoint(
                                x: last.x - 4 * path.lineWidth * cos(angle + delta),
                                y: last.y - 4 * path.lineWidth * sin(angle + delta)))
                    }
                }
            }
        }
        path.stroke()
    }
}

extension Markup {
    func fitted(to target: CGRect) -> Markup {
        var result = self
        result.bounds = target
        result.points = points.map { p in
            let x = (p.x - bounds.minX) / bounds.width
            let y = (p.y - bounds.minY) / bounds.height
            return CGPoint(
                x: min(1, max(0, target.minX + x * target.width)),
                y: min(1, max(0, target.minY + y * target.height)))
        }
        return result
    }
}
