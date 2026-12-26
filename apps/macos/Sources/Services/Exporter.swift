import AppKit
import ImageIO
import PDFKit
import PreviewOnKernel
import UniformTypeIdentifiers

enum RasterFormat: String, CaseIterable, Sendable {
    case png = "PNG"
    case jpeg = "JPEG"
    case tiff = "TIFF"
    case heic = "HEIC"
    case bmp = "BMP"
    var type: UTType {
        switch self {
        case .png: .png
        case .jpeg: .jpeg
        case .tiff: .tiff
        case .heic: .heic
        case .bmp: .bmp
        }
    }
    var available: Bool {
        (CGImageDestinationCopyTypeIdentifiers() as? [String])?.contains(type.identifier) == true
    }
    var opaque: Bool { self != .png && self != .tiff }
    var lossy: Bool { self == .jpeg || self == .heic }
}

struct RasterRequest: Sendable {
    var size: CGSize? = nil
    var longEdge: Int? = nil
    var quality: Double = 0.94
    var dpi: Int = 144

    static func supports(_ size: CGSize) -> Bool {
        let limit = CGFloat(DocumentSource.maxDimension)
        return (1...limit).contains(size.width) && (1...limit).contains(size.height)
            && size.width.rounded() == size.width && size.height.rounded() == size.height
            && size.width * size.height <= CGFloat(DocumentSource.maxPixels)
    }
}

enum Output: Sendable {
    case pdf
    case pagePDF(Int)
    case selectedPDF([Int])
    case image(Int, RasterFormat, RasterRequest = RasterRequest())

    static func png(_ index: Int, longEdge: Int? = nil) -> Self { .image(index, .png, .init(longEdge: longEdge)) }
    static func jpeg(_ index: Int, longEdge: Int? = nil, quality: Double = 0.94) -> Self {
        .image(index, .jpeg, .init(longEdge: longEdge, quality: quality))
    }
    var type: UTType {
        switch self {
        case .pdf, .pagePDF, .selectedPDF: .pdf
        case .image(_, let format, _): format.type
        }
    }
}

enum Exporter {
    static func data(for plan: Composition, output: Output) throws -> Data {
        guard !plan.snapshot.readOnly, plan.pages.allSatisfy({ plan.sources[$0.source]?.restriction == nil })
        else { throw DocumentError.readOnly }
        switch output {
        case .pdf:
            if let original = plan.singleOriginal { return original.data }
            return try validatedPDF(plan.document())
        case .selectedPDF(let indices):
            return try validatedPDF(plan.selectedDocument(indices))
        case .pagePDF(let index):
            return try validatedPDF(plan.selectedDocument([index]))
        case .image(let index, let format, let request):
            let page = try plan.individualPage(index)
            let isImage = plan.sources[plan.pages[index].source]?.isImage == true
            let layout = try RasterGeometry(page: page)
            let edge = request.longEdge ?? layout.suggestedEdge(isImage: isImage)
            guard let size = request.size ?? layout.pixels(longEdge: edge), RasterRequest.supports(size),
                (1...2400).contains(request.dpi), (0...1).contains(request.quality)
            else { throw DocumentError.imageSize }
            var options: [CFString: Any] = [
                kCGImagePropertyDPIWidth: request.dpi, kCGImagePropertyDPIHeight: request.dpi,
            ]
            if format.lossy { options[kCGImageDestinationLossyCompressionQuality] = request.quality }
            if format == .tiff { options[kCGImagePropertyTIFFDictionary] = [kCGImagePropertyTIFFCompression: 5] }
            let image = try draw(page, layout: layout, size: size, opaque: format.opaque)
            let data = NSMutableData()
            guard
                let destination = CGImageDestinationCreateWithData(
                    data, output.type.identifier as CFString, 1, nil)
            else { throw DocumentError.cannotRender }
            CGImageDestinationAddImage(destination, image, options as CFDictionary)
            guard CGImageDestinationFinalize(destination),
                let verified = CGImageSourceCreateWithData(data, nil),
                CGImageSourceGetCount(verified) == 1,
                let info = CGImageSourceCopyPropertiesAtIndex(verified, 0, nil) as? [CFString: Any],
                info[kCGImagePropertyPixelWidth] as? Int == image.width,
                info[kCGImagePropertyPixelHeight] as? Int == image.height
            else { throw DocumentError.verification }
            return data as Data
        }
    }

    private static func validatedPDF(_ doc: PDFDocument) throws -> Data {
        guard let data = doc.dataRepresentation(), let check = PDFDocument(data: data),
            check.pageCount == doc.pageCount, !check.isLocked,
            (check.outlineRoot?.numberOfChildren ?? 0) == (doc.outlineRoot?.numberOfChildren ?? 0)
        else { throw DocumentError.verification }
        for i in 0..<doc.pageCount {
            try Task.checkCancellation()
            guard let expected = doc.page(at: i), let actual = check.page(at: i),
                expected.rotation == actual.rotation,
                expected.annotations.count == actual.annotations.count
            else { throw DocumentError.verification }
            let a = expected.bounds(for: .cropBox)
            let b = actual.bounds(for: .cropBox)
            guard
                zip([a.minX, a.minY, a.width, a.height], [b.minX, b.minY, b.width, b.height])
                    .allSatisfy({ abs($0 - $1) < 0.05 })
            else { throw DocumentError.verification }
        }
        return data
    }

    static func write(
        _ plan: Composition, output: Output, to destination: URL, originals: [URL],
        review: ExportReview? = nil
    ) throws -> Int {
        try protect(originals, from: destination)
        let result: Data
        if case .pdf = output, let review, review.sessionID == plan.sessionID,
            review.revision == plan.snapshot.revision,
            let cached = review.cached, !plan.snapshot.readOnly
        {
            result = cached
        } else {
            result = try data(for: plan, output: output)
        }
        try Task.checkCancellation()
        try protect(originals, from: destination)
        try result.write(to: destination, options: .atomic)
        return result.count
    }

    static func protect(_ originals: [URL], from destination: URL) throws {
        guard destination.isFileURL else { throw DocumentError.original }
        let target = destination.standardizedFileURL.resolvingSymlinksInPath()
        let identity = try? target.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
        for url in originals {
            let original = url.standardizedFileURL.resolvingSymlinksInPath()
            if original == target { throw DocumentError.original }
            if let identity,
                let existing = try? original.resourceValues(forKeys: [.fileResourceIdentifierKey])
                    .fileResourceIdentifier,
                existing.isEqual(identity)
            {
                throw DocumentError.original
            }
        }
    }

    static func raster(_ page: PDFPage, scale: CGFloat, maxSide: CGFloat? = nil, opaque: Bool) throws -> CGImage {
        let layout = try RasterGeometry(page: page)
        let limit = maxSide ?? .infinity
        let requested = min(limit, max(layout.width, layout.height) * scale).rounded(.up)
        guard requested > 0, requested <= CGFloat(DocumentSource.maxDimension),
            let size = layout.pixels(longEdge: Int(requested))
        else { throw DocumentError.tooLarge }
        return try draw(page, layout: layout, size: size, opaque: opaque)
    }

    private static func draw(_ page: PDFPage, layout: RasterGeometry, size: CGSize, opaque: Bool) throws -> CGImage
    {
        // PDFPage.document is weak. Detached copies must have an owner for
        // the entire draw, including appearance streams for annotations.
        let owner = page.document ?? PDFDocument()
        if page.document == nil { owner.insert(page, at: 0) }
        defer { withExtendedLifetime(owner) {} }
        let w = size.width
        let h = size.height
        guard
            let context = CGContext(
                data: nil, width: Int(w), height: Int(h), bitsPerComponent: 8,
                bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw DocumentError.cannotRender }
        if opaque {
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: w, height: h))
        }
        context.interpolationQuality = .high
        context.scaleBy(x: w / layout.width, y: h / layout.height)
        page.draw(with: .cropBox, to: context)
        guard let image = context.makeImage() else { throw DocumentError.cannotRender }
        return image
    }
}
