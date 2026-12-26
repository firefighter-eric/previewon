import PDFKit
import SwiftUI

final class ReaderView: PDFView, @preconcurrency PDFPageOverlayViewProvider {
    weak var workspace: Workspace?
    private weak var locatedPage: PDFPage?
    private var locatedBounds: CGRect?
    private let overlays = NSMapTable<PDFPage, LineOverlay>.weakToWeakObjects()

    func pdfView(_ view: PDFView, overlayViewFor page: PDFPage) -> NSView? {
        let overlay = LineOverlay()
        overlay.reader = self
        overlay.page = page
        if page === locatedPage { overlay.area = locatedBounds }
        overlays.setObject(overlay, forKey: page)
        return overlay
    }

    func locate(_ area: CGRect, on page: PDFPage) {
        clearLocation()
        locatedPage = page
        locatedBounds = area
        go(to: area, on: page)
        overlays.object(forKey: page)?.area = area
    }

    func clearLocation() {
        if let locatedPage { overlays.object(forKey: locatedPage)?.area = nil }
        locatedPage = nil
        locatedBounds = nil
    }

    func pageFrame(_ page: PDFPage) -> CGRect {
        var rect = convert(page.bounds(for: .cropBox), from: page)
        if !isFlipped { rect.origin.y = bounds.height - rect.maxY }
        return rect
    }

    override func keyDown(with event: NSEvent) {
        guard let workspace else { return super.keyDown(with: event) }
        if workspace.overview && [36, 53, 76].contains(event.keyCode) {
            workspace.toggleOverview()
            return
        }
        if event.keyCode == 53 {
            if workspace.cropMode {
                workspace.cancelCrop()
                return
            }
            if workspace.searchVisible {
                workspace.closeSearch()
                return
            }
            if workspace.markup.visible {
                if workspace.markup.tool != .pointer {
                    workspace.chooseTool(.pointer)
                } else {
                    workspace.toggleMarkup()
                }
                return
            }
            if workspace.inspector != nil {
                workspace.show(nil)
                return
            }
        }
        if workspace.markup.visible && event.modifierFlags.intersection([.command, .option, .control]).isEmpty {
            if [36, 76].contains(event.keyCode) {
                if let mark = workspace.selectedMark, mark.kind == .note || mark.kind == .text {
                    workspace.editText(mark, replacing: workspace.markup.selected)
                    return
                }
                if let kind = workspace.markup.activeKind {
                    workspace.insertCentered(kind)
                    return
                }
            }
            if workspace.selectedMark != nil {
                let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
                switch event.keyCode {
                case 123:
                    workspace.nudge(-step, 0)
                    return
                case 124:
                    workspace.nudge(step, 0)
                    return
                case 125:
                    workspace.nudge(0, step)
                    return
                case 126:
                    workspace.nudge(0, -step)
                    return
                default: break
                }
            }
        }
        if event.modifierFlags.intersection([.command, .option, .shift, .control]).isEmpty {
            switch event.keyCode {
            case 123, 116:
                workspace.go(workspace.previousPage)
                return
            case 124, 121:
                workspace.go(workspace.nextPage)
                return
            case 51, 117:
                if workspace.selectedMark != nil {
                    workspace.removeMark()
                    return
                }
            case 115:
                workspace.go(0)
                return
            case 119:
                workspace.go(workspace.pages.count - 1)
                return
            default: break
            }
        }
        super.keyDown(with: event)
    }
}

/// A transient reading aid. It never becomes a PDF annotation or part of an export.
private final class LineOverlay: NSView {
    weak var reader: ReaderView?
    weak var page: PDFPage?
    var area: CGRect? { didSet { needsDisplay = true } }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let reader, let page, let area else { return }
        let rect = convert(reader.convert(area, from: page), from: reader).insetBy(dx: -2, dy: -2)
        let path = NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3)
        NSColor.systemBlue.withAlphaComponent(0.17).setFill()
        path.fill()
        NSColor.systemBlue.setStroke()
        path.lineWidth = 1.5
        path.stroke()
    }
}

struct DocumentCanvas: NSViewRepresentable {
    let reader: ReaderView
    func makeNSView(context: Context) -> ReaderView { reader }
    func updateNSView(_ view: ReaderView, context: Context) {}
}
