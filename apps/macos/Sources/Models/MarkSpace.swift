import CoreGraphics
import PreviewOnKernel

/// Geometry shared by drag previews, hit testing and committed annotations.
/// View points have a top-left origin. Page coordinates refer to the original
/// PDF crop box before any rotations or nested crops in this session.
struct MarkSpace: Equatable {
    let frame: CGRect
    let crop: CGRect
    let turns: Int
    let scale: CGFloat

    private func transform(_ u: CGFloat, _ v: CGFloat) -> CGPoint {
        switch (turns % 4 + 4) % 4 {
        case 1: CGPoint(x: v, y: u)
        case 2: CGPoint(x: 1 - u, y: v)
        case 3: CGPoint(x: 1 - v, y: 1 - u)
        default: CGPoint(x: u, y: 1 - v)
        }
    }

    func clamp(_ point: CGPoint) -> CGPoint {
        CGPoint(x: min(frame.maxX, max(frame.minX, point.x)), y: min(frame.maxY, max(frame.minY, point.y)))
    }

    func pagePoint(_ point: CGPoint) -> CGPoint {
        let p = clamp(point)
        let normalized = transform((p.x - frame.minX) / frame.width, (p.y - frame.minY) / frame.height)
        return CGPoint(
            x: min(1, max(0, crop.minX + normalized.x * crop.width)),
            y: min(1, max(0, crop.minY + normalized.y * crop.height)))
    }

    func viewPoint(_ point: CGPoint) -> CGPoint {
        let normalized = transform((point.x - crop.minX) / crop.width, (point.y - crop.minY) / crop.height)
        return CGPoint(x: frame.minX + normalized.x * frame.width, y: frame.minY + normalized.y * frame.height)
    }

    func viewRect(_ rect: CGRect) -> CGRect {
        bounds(viewPoint(rect.origin), viewPoint(CGPoint(x: rect.maxX, y: rect.maxY)))
    }

    private func bounds(_ a: CGPoint, _ b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
    }

    func pageRect(_ rect: CGRect) -> CGRect {
        bounds(pagePoint(rect.origin), pagePoint(CGPoint(x: rect.maxX, y: rect.maxY)))
    }

    func moved(_ mark: Markup, from: CGPoint, to: CGPoint) -> Markup {
        let anchor = pagePoint(from)
        let end = pagePoint(to)
        var result = mark
        let dx = max(-mark.bounds.minX, min(1 - mark.bounds.maxX, end.x - anchor.x))
        let dy = max(-mark.bounds.minY, min(1 - mark.bounds.maxY, end.y - anchor.y))
        result.bounds = mark.bounds.offsetBy(dx: dx, dy: dy)
        result.points = mark.points.map { CGPoint(x: min(1, max(0, $0.x + dx)), y: min(1, max(0, $0.y + dy))) }
        return result
    }

    func drawing(_ kind: MarkKind, samples: [CGPoint], color: UInt32, weight: Double, size: Double) -> Markup? {
        guard let start = samples.first, let end = samples.last, frame.width > 0, frame.height > 0 else {
            return nil
        }
        var rect = bounds(start, end)
        var vertices = [CGPoint]()
        switch kind {
        case .text, .note:
            let note = kind == .note
            if note || rect.width < 20 || rect.height < 12 {
                let width = min(frame.width, (note ? 22 : 232) * scale)
                let height = min(frame.height, (note ? 22 : max(58, size * 2.7)) * scale)
                let proposed = CGPoint(x: start.x - (note ? width / 2 : 4), y: start.y - (note ? height / 2 : 4))
                rect = CGRect(
                    x: max(frame.minX, min(proposed.x, frame.maxX - width)),
                    y: max(frame.minY, min(proposed.y, frame.maxY - height)), width: width, height: height)
            }
        case .arrow, .line, .signature, .ink:
            let freehand = kind == .signature || kind == .ink
            let path = freehand ? samples : [start, end]
            if freehand {
                for p in samples { rect = rect.union(CGRect(origin: p, size: .zero)) }
            }
            guard path.count > 1, max(rect.width, rect.height) >= 2 else { return nil }
            let margin = max(1.5, weight * scale * (kind == .arrow ? 4 : 0.75))
            rect = rect.insetBy(dx: -margin, dy: -margin)
            vertices = path.map(pagePoint)
        case .polygon:
            guard rect.width >= 6 && rect.height >= 6 else { return nil }
            vertices = (0..<6).map { i in
                let angle = Double(i) * .pi / 3
                return pagePoint(
                    CGPoint(
                        x: rect.midX + rect.width * 0.48 * cos(angle),
                        y: rect.midY + rect.height * 0.48 * sin(angle)))
            }
        default:
            guard rect.width >= 3, rect.height >= 3 else { return nil }
        }
        let cropped = rect.intersection(frame)
        guard !cropped.isEmpty else { return nil }
        return Markup(
            kind: kind, bounds: pageRect(cropped), color: color, weight: weight, size: size, points: vertices)
    }
}
