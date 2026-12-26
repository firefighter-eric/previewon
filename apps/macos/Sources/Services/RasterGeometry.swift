import PDFKit

/// Work in displayed coordinates. The preview and encoder must agree on
/// which side is longer after accounting for source rotation and cropping.
struct RasterGeometry: Sendable {
    let width: CGFloat
    let height: CGFloat

    init(page: PDFPage) throws {
        let box = page.bounds(for: .cropBox)
        let sideways = page.rotation % 180 != 0
        width = sideways ? box.height : box.width
        height = sideways ? box.width : box.height
        guard width.isFinite, height.isFinite, width > 0, height > 0 else {
            throw DocumentError.invalidPage
        }
    }

    func pixels(longEdge: Int) -> CGSize? {
        guard (1...DocumentSource.maxDimension).contains(longEdge) else { return nil }
        let edge = CGFloat(longEdge)
        let ratio = min(width, height) / max(width, height)
        let shorter = max(1, (edge * ratio).rounded())
        guard edge * shorter <= CGFloat(DocumentSource.maxPixels) else { return nil }
        return width >= height ? CGSize(width: edge, height: shorter) : CGSize(width: shorter, height: edge)
    }

    var maximum: Int {
        var low = 1
        var high = DocumentSource.maxDimension
        while low < high {
            let middle = (low + high + 1) / 2
            if pixels(longEdge: middle) == nil { high = middle - 1 } else { low = middle }
        }
        return low
    }

    func suggestedEdge(isImage: Bool) -> Int {
        let size = max(width, height) * (isImage ? 1 : 2)
        return max(1, Int(min(size.rounded(.up), CGFloat(maximum))))
    }
}
