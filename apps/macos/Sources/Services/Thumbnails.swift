import AppKit
import PDFKit
import PreviewOnKernel

/// One serial background cache per window. Never hand out PDFKit objects.
/// A visible thumbnail stays valid as a page moves, since its key is content.
actor Thumbnails {
    private let cache = NSCache<NSString, CGImage>()
    private var active: (id: UInt64, pdf: PDFDocument)?

    init() { cache.totalCostLimit = 32 * 1024 * 1024 }

    func image(_ page: Page, from source: DocumentSource) throws -> CGImage {
        try Task.checkCancellation()
        let key = "\(page.id)-\(page.layer.version)-\(page.turns)-\(page.crop)-\(page.highlights)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        if active?.id != source.id {
            guard let doc = PDFDocument(data: source.data) else { throw DocumentError.invalidPage }
            active = (source.id, doc)
        }
        guard let doc = active?.pdf else { throw DocumentError.invalidPage }
        return try autoreleasepool {
            let copy = try Composition.compose(page, from: doc, source: source)
            let image = try Exporter.raster(copy, scale: 2, maxSide: 288, opaque: true)
            cache.setObject(image, forKey: key, cost: image.bytesPerRow * image.height)
            return image
        }
    }
}
