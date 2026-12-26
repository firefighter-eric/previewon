import AppKit
import PDFKit
import PreviewOnKernel

extension NSColor {
    convenience init(rgb: UInt32, opacity: CGFloat = 1) {
        self.init(
            srgbRed: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: opacity)
    }
}

extension MarkKind {
    var title: String {
        switch self {
        case .highlight: "高亮"
        case .underline: "下划线"
        case .strikeOut: "删除线"
        case .rectangle: "矩形"
        case .ellipse: "椭圆"
        case .line: "线段"
        case .arrow: "箭头"
        case .ink: "绘制"
        case .text: "文字框"
        case .note: "备注"
        case .signature: "手写签名"
        case .star: "星形"
        case .polygon: "多边形"
        }
    }

    var symbol: String {
        switch self {
        case .highlight: "highlighter"
        case .underline: "underline"
        case .strikeOut: "strikethrough"
        case .rectangle: "rectangle"
        case .ellipse: "circle"
        case .line: "line.diagonal"
        case .arrow: "arrow.up.right"
        case .ink: "scribble.variable"
        case .text: "character.textbox"
        case .note: "note.text"
        case .signature: "signature"
        case .star: "star"
        case .polygon: "hexagon"
        }
    }

    var subtype: PDFAnnotationSubtype {
        switch self {
        case .highlight: .highlight
        case .underline: .underline
        case .strikeOut: .strikeOut
        case .rectangle: .square
        case .ellipse: .circle
        case .line, .arrow: .line
        case .ink, .signature, .star, .polygon: .ink
        case .text: .freeText
        case .note: .text
        }
    }

    var targetsText: Bool { self == .highlight || self == .underline || self == .strikeOut }
}

/// PDFKit expects line, ink and quad vertices relative to the annotation.
/// Our kernel uses absolute coordinates in the original crop box for every tool.
extension Markup {
    func annotation(in box: CGRect) -> PDFAnnotation {
        let rect = bounds.expanded(in: box)
        let result = PDFAnnotation(bounds: rect, forType: kind.subtype, withProperties: nil)
        let ink = NSColor(rgb: color)
        result.color = ink
        result.shouldPrint = true
        result.shouldDisplay = true
        let border = PDFBorder()
        border.lineWidth = weight
        let corners = points.map {
            CGPoint(x: box.minX + $0.x * box.width - rect.minX, y: box.minY + $0.y * box.height - rect.minY)
        }
        switch kind {
        case .highlight, .underline, .strikeOut:
            if kind == .highlight { result.color = NSColor(rgb: color, opacity: 0.52) }
            result.quadrilateralPoints = [
                NSValue(point: CGPoint(x: 0, y: rect.height)),
                NSValue(point: CGPoint(x: rect.width, y: rect.height)),
                NSValue(point: .zero), NSValue(point: CGPoint(x: rect.width, y: 0)),
            ]
        case .rectangle, .ellipse:
            result.border = border
            if fill != 0 { result.interiorColor = NSColor(rgb: fill) }
        case .line, .arrow:
            result.border = border
            if corners.count == 2 {
                result.startPoint = corners[0]
                result.endPoint = corners[1]
            }
            result.startLineStyle = .none
            result.endLineStyle = kind == .arrow ? .closedArrow : .none
            if kind == .arrow { result.interiorColor = ink }
        case .ink, .signature, .star, .polygon:
            result.border = border
            let path = NSBezierPath()
            let vertices =
                kind == .star
                ? Self.star(
                    in: CGRect(origin: .zero, size: rect.size)
                        .insetBy(dx: weight / 2, dy: weight / 2)) : corners
            for (i, point) in vertices.enumerated() {
                if i == 0 { path.move(to: point) } else { path.line(to: point) }
            }
            if kind == .star || kind == .polygon, let start = vertices.first { path.line(to: start) }
            result.add(path)
        case .text:
            border.lineWidth = 0
            result.border = border
            result.color = .clear
            result.font = NSFont(name: "PingFangSC-Regular", size: size) ?? NSFont.systemFont(ofSize: size)
            result.fontColor = ink
            result.alignment = traits >> 2 == 2 ? .right : traits >> 2 == 1 ? .center : .left
            result.contents = text
        case .note:
            result.iconType = .note
            result.contents = text
        }
        return result
    }

    static func star(in rect: CGRect) -> [CGPoint] {
        (0..<10).map { i in
            let angle = Double.pi * (0.5 + Double(i) / 5)
            let radius = i.isMultiple(of: 2) ? 0.5 : 0.21
            return CGPoint(
                x: rect.midX + rect.width * radius * cos(angle), y: rect.midY + rect.height * radius * sin(angle))
        }
    }
}
