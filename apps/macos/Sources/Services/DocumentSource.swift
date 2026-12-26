import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import PreviewOnKernel
import UniformTypeIdentifiers

/// Immutable input bytes. Workers construct their own PDF objects. They never
/// exchange PDFKit handles with the main thread or depend on a live file path.
struct DocumentSource: Sendable, Identifiable {
    enum Restriction: String, Sendable {
        case permissions = "有权限限制的 PDF"
        case catalog = "无法验证文档结构"
        case forms = "含表单或数字签名"
        case attachments = "含附件或文件集合"
        case pageStructure = "无法验证页面结构"
        case annotations = "页面含大量注解"
        case embedded = "含嵌入内容"
    }

    let id: UInt64
    let url: URL?
    let name: String
    let format: String
    let data: Data
    let inputSize: Int
    let count: Int
    let restriction: Restriction?
    let imageInfo: [ImageMetadata]
    let variants = ImageVariants()
    // The normalized PDF for an image may have a different creation date
    // each time. Preserve only a digest of its original bytes for comparison.
    private let imageIdentity: SHA256.Digest?
    var identity: SHA256.Digest { imageIdentity ?? SHA256.hash(data: data) }

    var descriptor: Source { Source(id: id, count: count) }
    var isImage: Bool { format != "PDF" }

    static let types: [UTType] =
        [.pdf, .jpeg, .png, .heic, .heif, .webP, .tiff, .gif, .bmp, .ico, .icns]
        + ["public.avif", "public.jpeg-2000"].compactMap { UTType($0) }
    static let byteLimit = 512 * 1024 * 1024
    static let maxPixels = 48_000_000
    static let maxDimension = 32_768

    static func load(_ urls: [URL], startingAt id: UInt64, budget: Int = byteLimit) throws -> [Self] {
        guard !urls.isEmpty else { throw DocumentError.empty }
        guard urls.count <= 128 else { throw DocumentError.tooLarge }
        var remaining = budget
        var totalPages = 0
        var result: [Self] = []
        for (offset, url) in urls.enumerated() {
            try Task.checkCancellation()
            let file = try autoreleasepool { () throws -> Self in
                guard url.isFileURL else { throw DocumentError.unsupported }
                let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                guard values.isRegularFile == true, let size = values.fileSize,
                    size > 0
                else { throw DocumentError.invalid(url.lastPathComponent) }
                guard size <= remaining else { throw DocumentError.tooLarge }
                let data = try Data(contentsOf: url)
                guard data.count <= remaining else { throw DocumentError.tooLarge }
                return try decode(data, id: id + UInt64(offset), name: url.lastPathComponent, url: url)
            }
            remaining -= file.data.count
            totalPages += file.count
            guard totalPages <= Kernel.maxPages, remaining >= 0 else { throw DocumentError.tooLarge }
            result.append(file)
        }
        return result
    }

    static func decode(_ bytes: Data, id: UInt64, name: String, url: URL? = nil) throws -> Self {
        guard bytes.count <= byteLimit else { throw DocumentError.tooLarge }
        let pdf = bytes.prefix(1024).range(of: Data("%PDF-".utf8)) != nil
        let data: Data
        let format: String
        var imageInfo: [ImageMetadata] = []
        if pdf {
            data = bytes
            format = "PDF"
        } else {
            guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
                let identifier = CGImageSourceGetType(source) as String?,
                let type = UTType(identifier), types.dropFirst().contains(where: { type.conforms(to: $0) })
            else { throw DocumentError.unsupported }
            let count = CGImageSourceGetCount(source)
            guard count > 0, count <= 256 else { throw DocumentError.tooLarge }
            var budget = maxPixels
            for i in 0..<count {
                let info = try ImageMetadata(source, index: i)
                budget -= info.width * info.height
                guard budget >= 0 else { throw DocumentError.tooLarge }
                imageInfo.append(info)
            }
            data = try imagePDF(count: count) { i in
                let info = imageInfo[i]
                let image: CGImage?
                // Preserve the original JPEG stream in the common one-photo case.
                if count == 1, type.conforms(to: .jpeg), let input = CGDataProvider(data: bytes as CFData) {
                    image = CGImage(
                        jpegDataProviderSource: input, decode: nil, shouldInterpolate: true, intent: .defaultIntent
                    )
                } else {
                    image = CGImageSourceCreateImageAtIndex(source, i, nil)
                }
                guard let image, image.width == info.width, image.height == info.height else {
                    throw DocumentError.invalid(name)
                }
                return (image, info.orientation)
            }
            format = type.preferredFilenameExtension?.uppercased() ?? "Image"
        }

        guard let provider = CGDataProvider(data: data as CFData),
            let doc = CGPDFDocument(provider)
        else { throw DocumentError.invalid(name) }
        if !doc.isUnlocked { throw DocumentError.locked }
        guard doc.numberOfPages > 0 else { throw DocumentError.invalid(name) }
        guard doc.numberOfPages <= Kernel.maxPages else { throw DocumentError.tooLarge }
        let reason = restrictionForPDF(doc)
        return Self(
            id: id, url: url, name: name, format: format, data: data, inputSize: bytes.count,
            count: doc.numberOfPages, restriction: reason, imageInfo: imageInfo,
            imageIdentity: pdf ? nil : SHA256.hash(data: bytes))
    }

    private static func restrictionForPDF(_ document: CGPDFDocument) -> Restriction? {
        if document.isEncrypted || !document.allowsCopying || !document.allowsPrinting {
            return .permissions
        }
        guard let catalog = document.catalog else { return .catalog }
        func has(_ dictionary: CGPDFDictionaryRef, _ key: String) -> Bool {
            var item: CGPDFObjectRef?
            return CGPDFDictionaryGetObject(dictionary, key, &item)
        }
        if has(catalog, "AcroForm") || has(catalog, "Perms") {
            return .forms
        }
        var names: CGPDFDictionaryRef?
        if has(catalog, "Collection") || has(catalog, "AF")
            || (CGPDFDictionaryGetDictionary(catalog, "Names", &names)
                && names.map { has($0, "EmbeddedFiles") } == true)
        {
            return .attachments
        }
        // Some PDF writers only emit page-local widgets, without a catalog
        // AcroForm. Check dictionaries, without rendering or decoding images.
        for index in 1...document.numberOfPages {
            guard let page = document.page(at: index), let dict = page.dictionary else {
                return .pageStructure
            }
            var items: CGPDFArrayRef?
            guard CGPDFDictionaryGetArray(dict, "Annots", &items), let items else { continue }
            let count = CGPDFArrayGetCount(items)
            if count > 10_000 { return .annotations }
            for i in 0..<count {
                var item: CGPDFDictionaryRef?
                var subtype: UnsafePointer<CChar>?
                guard CGPDFArrayGetDictionary(items, i, &item), let item,
                    CGPDFDictionaryGetName(item, "Subtype", &subtype), let subtype
                else { continue }
                switch String(cString: subtype) {
                case "Widget": return .forms
                case "FileAttachment", "RichMedia", "3D": return .embedded
                default: break
                }
            }
        }
        return nil
    }

    static func blank(id: UInt64, size: CGSize) throws -> Self {
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0,
            max(size.width, size.height) <= CGFloat(maxDimension)
        else { throw DocumentError.imageSize }
        let out = NSMutableData()
        var box = CGRect(origin: .zero, size: size)
        guard let consumer = CGDataConsumer(data: out),
            let context = CGContext(consumer: consumer, mediaBox: &box, nil)
        else { throw DocumentError.cannotRender }
        context.beginPDFPage(nil)
        context.endPDFPage()
        context.closePDF()
        return try decode(out as Data, id: id, name: "空白页")
    }

    static func imagePDF(_ image: CGImage) throws -> Data {
        try imagePDF(count: 1) { _ in (image, 1) }
    }

    private static func imagePDF(count: Int, get: (Int) throws -> (CGImage, Int)) throws -> Data {
        let out = NSMutableData()
        guard let consumer = CGDataConsumer(data: out),
            let context = CGContext(consumer: consumer, mediaBox: nil, nil)
        else { throw DocumentError.cannotRender }
        for i in 0..<count {
            try Task.checkCancellation()
            try autoreleasepool {
                let (image, orientation) = try get(i)
                draw(image, orientation: orientation, into: context)
            }
            guard out.length <= byteLimit else { throw DocumentError.tooLarge }
        }
        context.closePDF()
        guard out.length <= byteLimit else { throw DocumentError.tooLarge }
        return out as Data
    }

    private static func draw(_ image: CGImage, orientation: Int, into context: CGContext) {
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        let sideways = (5...8).contains(orientation)
        var page = CGRect(x: 0, y: 0, width: sideways ? height : width, height: sideways ? width : height)
        let box = Data(bytes: &page, count: MemoryLayout<CGRect>.size)
        context.beginPDFPage([kCGPDFContextMediaBox: box] as CFDictionary)
        // Apply EXIF in bottom-left PDF coordinates, leaving the pixels intact.
        let transform: CGAffineTransform =
            switch orientation {
            case 2: .init(a: -1, b: 0, c: 0, d: 1, tx: width, ty: 0)
            case 3: .init(a: -1, b: 0, c: 0, d: -1, tx: width, ty: height)
            case 4: .init(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: height)
            case 5: .init(a: 0, b: -1, c: -1, d: 0, tx: height, ty: width)
            case 6: .init(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: width)
            case 7: .init(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0)
            case 8: .init(a: 0, b: 1, c: -1, d: 0, tx: height, ty: 0)
            default: .identity
            }
        context.concatenate(transform)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        context.endPDFPage()
    }
}
