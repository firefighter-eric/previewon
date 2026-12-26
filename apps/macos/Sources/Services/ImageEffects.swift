import Accelerate
import AppKit
import PDFKit
import PreviewOnKernel

extension PageStyle {
    var hasImageEffects: Bool {
        var value = self
        value.bookmarked = false
        return value != PageStyle()
    }

    mutating func flip(horizontal: Bool, turns: Int) {
        if horizontal == turns.isMultiple(of: 2) { flipX.toggle() } else { flipY.toggle() }
    }
}

/// One cache per immutable source. NSCache synchronizes its own operations.
/// Only immutable, encoded bytes cross threads, never a PDFKit page or view.
final class ImageVariants: @unchecked Sendable {
    private let memory = NSCache<NSString, NSData>()

    init() { memory.totalCostLimit = 32 * 1024 * 1024 }

    func data(page: PDFPage, offset: Int, style: PageStyle) throws -> Data {
        let values = [
            style.exposure, style.brightness, style.contrast, style.saturation, style.warmth, style.sharpness,
        ]
        let digest = values.map { String($0.bitPattern, radix: 16) }.joined(separator: "-")
        let key = "\(offset)/\(style.flipX)/\(style.flipY)/\(style.background)/\(digest)" as NSString
        if let found = memory.object(forKey: key) { return found as Data }
        let image = try Self.render(page: page, style: style)
        try Task.checkCancellation()
        let data = try DocumentSource.imagePDF(image)
        memory.setObject(data as NSData, forKey: key, cost: data.count)
        return data
    }

    static func render(page: PDFPage, style: PageStyle, edge: Int? = nil) throws -> CGImage {
        let layout = try RasterGeometry(page: page)
        let px = min(Int(max(layout.width, layout.height).rounded()), edge ?? DocumentSource.maxDimension)
        guard let size = layout.pixels(longEdge: px), RasterRequest.supports(size) else {
            throw DocumentError.imageSize
        }
        let w = Int(size.width)
        let h = Int(size.height)
        let config = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let ctx = CGContext(
                data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 4 * w, space: space,
                bitmapInfo: config),
            let raw = ctx.data
        else { throw DocumentError.cannotRender }
        ctx.interpolationQuality = .high
        ctx.translateBy(x: style.flipX ? size.width : 0, y: style.flipY ? size.height : 0)
        ctx.scaleBy(
            x: size.width / layout.width * (style.flipX ? -1 : 1),
            y: size.height / layout.height * (style.flipY ? -1 : 1))
        page.draw(with: .cropBox, to: ctx)
        ctx.flush()
        try Task.checkCancellation()
        var buffer = vImage_Buffer(
            data: raw, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: 4 * w)
        var result = buffer
        let flags = vImage_Flags(kvImageNoFlags)
        guard vImageUnpremultiplyData_RGBA8888(&buffer, &result, flags) == kvImageNoError else {
            throw DocumentError.cannotRender
        }
        try style.adjust(UnsafeMutableRawBufferPointer(start: raw, count: 4 * w * h), width: w, height: h)
        guard vImagePremultiplyData_RGBA8888(&buffer, &result, flags) == kvImageNoError,
            let image = ctx.makeImage()
        else { throw DocumentError.cannotRender }
        return image
    }
}

extension DocumentSource {
    func adjusted(_ original: PDFPage, offset: Int, style: PageStyle) throws -> PDFPage {
        guard isImage else { throw DocumentError.unsupported }
        let data = try variants.data(page: original, offset: offset, style: style)
        guard let output = PDFDocument(data: data), let item = output.page(at: 0)?.copy() as? PDFPage else {
            throw DocumentError.cannotRender
        }
        return item
    }
}
