import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import PreviewOnKernel
import Testing
import UniformTypeIdentifiers

@testable import MacWorkspace

private func orientedJPEG(_ orientation: Int) throws -> Data {
    let ctx = try #require(
        CGContext(
            data: nil, width: 96, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    // Red, green, blue and black in visual reading order.
    for (i, rgb) in [[1, 0, 0], [0, 1, 0], [0, 0, 1], [0, 0, 0]].enumerated() {
        ctx.setFillColor(red: CGFloat(rgb[0]), green: CGFloat(rgb[1]), blue: CGFloat(rgb[2]), alpha: 1)
        ctx.fill(CGRect(x: (i % 2) * 48, y: i < 2 ? 32 : 0, width: 48, height: 32))
    }
    let data = NSMutableData()
    let dst = try #require(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
    let image = try #require(ctx.makeImage())
    CGImageDestinationAddImage(dst, image, [kCGImagePropertyOrientation: orientation] as CFDictionary)
    try #require(CGImageDestinationFinalize(dst))
    return data as Data
}

/// Check pixels in reading order, independent of the input's color space and layout.
private func quadrants(_ image: CGImage) throws -> String {
    let w = image.width
    let h = image.height
    let ctx = try #require(
        CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 4 * w,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    ctx.draw(image, in: .init(x: 0, y: 0, width: w, height: h))
    let bytes = try #require(ctx.data).assumingMemoryBound(to: UInt8.self)
    var result = ""
    for y in [h / 4, h * 3 / 4] {
        for x in [w / 4, w * 3 / 4] {
            let p = (w * y + x) * 4
            if bytes[p + 3] < 32 {
                result += "T"
            } else if bytes[p] > 192 && bytes[p + 1] < 60 {
                result += "R"
            } else if bytes[p + 1] > 192 && bytes[p + 2] < 60 {
                result += "G"
            } else if bytes[p + 2] > 192 && bytes[p] < 60 {
                result += "B"
            } else if bytes[p] < 60 && bytes[p + 1] < 60 && bytes[p + 2] < 60 {
                result += "K"
            } else if bytes[p] > 225 && bytes[p + 1] > 225 && bytes[p + 2] > 225 {
                result += "W"
            } else {
                result += "?"
            }
        }
    }
    return result
}

@Test @MainActor func imageOrientationAndRotation() throws {
    for (index, expected) in ["RGBK", "GRKB", "KBGR", "BKRG", "RBGK", "BRKG", "KGBR", "GKRB"].enumerated() {
        let jpeg = try orientedJPEG(index + 1)
        let source = try DocumentSource.decode(jpeg, id: 1, name: "Image.jpg")
        let book = try Book(sources: [source])
        let raster = try Exporter.raster(book.plan.individualPage(0), scale: 1, opaque: true)
        #expect(raster.width == (index < 4 ? 96 : 64))
        #expect(try quadrants(raster) == expected)
        _ = try book.apply(.right, at: 0)
        let rotated = try Exporter.raster(book.plan.individualPage(0), scale: 1, opaque: true)
        let characters = Array(expected)
        let target = String([characters[2], characters[0], characters[3], characters[1]])
        #expect(try quadrants(rotated) == target)
        _ = try book.apply(.crop(CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)), at: 0)
        let cropped = try Exporter.raster(book.plan.individualPage(0), scale: 1, opaque: true)
        #expect(try quadrants(cropped) == String(repeating: String(characters[1]), count: 4))
    }
}

@Test @MainActor func pngTransparency() throws {
    let source = try DocumentSource.decode(fixturePNG(), id: 1, name: "Red.png")
    let book = try Book(sources: [source])
    let bytes = try Exporter.data(for: book.plan, output: .png(0))
    let dataSource = try #require(CGImageSourceCreateWithData(bytes as CFData, nil))
    let image = try #require(CGImageSourceCreateImageAtIndex(dataSource, 0, nil))
    #expect(try quadrants(image) == "RTRT")
}

@Test @MainActor func imageExportResizesByDisplayedLongEdge() throws {
    let source = try DocumentSource.decode(fixturePNG(), id: 1, name: "Red.png")
    let book = try Book(sources: [source])
    _ = try book.apply(.right, at: 0)
    let page = try #require(book.pdf.page(at: 0))
    let controls = try ImageExportControls(page: page, isImage: true, format: .png)
    #expect(controls.defaultEdge == 120)
    #expect(controls.pixels == CGSize(width: 80, height: 120))
    controls.longEdge = "48"
    #expect(controls.pixels == CGSize(width: 32, height: 48))
    let png = try Exporter.data(for: book.plan, output: controls.configured(.png(0)))
    let dataSource = try #require(CGImageSourceCreateWithData(png as CFData, nil))
    let image = try #require(CGImageSourceCreateImageAtIndex(dataSource, 0, nil))
    #expect(image.width == 32 && image.height == 48)
    #expect(try quadrants(image) == "RRTT")
    let jpeg = try Exporter.data(for: book.plan, output: .jpeg(0, longEdge: 93, quality: 0.72))
    let jpegData = try #require(CGImageSourceCreateWithData(jpeg as CFData, nil))
    let photo = try #require(CGImageSourceCreateImageAtIndex(jpegData, 0, nil))
    #expect(photo.width == 62 && photo.height == 93)
    #expect(try quadrants(photo) == "RRWW")
    #expect(controls.layout.pixels(longEdge: controls.maximum) != nil)
    #expect(controls.layout.pixels(longEdge: controls.maximum + 1) == nil)
    for value in ["", "-2", "3.5", "0", "640x480", String(controls.maximum + 1)] {
        controls.longEdge = value
        #expect(controls.pixels == nil)
        #expect(throws: DocumentError.self) { try controls.configured(.png(0)) }
    }
    #expect(throws: DocumentError.self) { try Exporter.data(for: book.plan, output: .png(0, longEdge: Int.max)) }
    #expect(throws: DocumentError.self) { try Exporter.data(for: book.plan, output: .jpeg(0, quality: .nan)) }
}

@Test func reorderUsesVisibleRowsAndCancelsOutsideSidebar() {
    let size = CGSize(width: 180, height: 320)
    let frames: [UInt64: CGRect] = [
        4: CGRect(x: 9, y: -200, width: 160, height: 120),
        5: CGRect(x: 9, y: -30, width: 160, height: 120),
        6: CGRect(x: 9, y: 98, width: 160, height: 180),
        7: CGRect(x: 9, y: 286, width: 160, height: 120),
    ]
    var drag = PageDrag(source: 6, location: CGPoint(x: 90, y: 12))
    #expect(drag.target(in: frames, size: size) == 5)
    #expect(drag.scrollStep(in: size) == -1)
    drag.location.y = 302
    #expect(drag.target(in: frames, size: size) == 7)
    #expect(drag.scrollStep(in: size) == 1)
    drag.location.x = 190
    #expect(drag.target(in: frames, size: size) == nil)
    #expect(drag.scrollStep(in: size) == 0)
}

@Test @MainActor func imageEffectsUseRustAndRespectAlphaHistoryAndOrientation() throws {
    let source = try DocumentSource.decode(orientedJPEG(1), id: 1, name: "colors.jpg")
    let book = try Book(sources: [source])
    var style = PageStyle()
    style.flipX = true
    _ = try book.apply(.style(style), at: 0)
    func visible() throws -> String {
        try quadrants(Exporter.raster(book.plan.individualPage(0), scale: 1, opaque: false))
    }
    #expect(try visible() == "GRKB")
    _ = try book.apply(.right, at: 0)
    #expect(try visible() == "KGBR")
    style.flip(horizontal: true, turns: 1)
    _ = try book.apply(.style(style), at: 0)
    #expect(try visible() == "GKRB")
    _ = try book.apply(.undo, at: 0)
    #expect(try visible() == "KGBR")
    _ = try book.apply(.undo, at: 0)
    _ = try book.apply(.undo, at: 0)
    #expect(try visible() == "RGBK")
    #expect(!book.plan.snapshot.dirty)
    let transparent = try DocumentSource.decode(fixturePNG(), id: 1, name: "transparent.png")
    let alpha = try Book(sources: [transparent])
    var gray = PageStyle()
    gray.flipX = true
    gray.saturation = -1
    _ = try alpha.apply(.style(gray), at: 0)
    let data = try Exporter.data(for: alpha.plan, output: .png(0))
    let png = try #require(CGImageSourceCreateWithData(data as CFData, nil))
    let frame = try #require(CGImageSourceCreateImageAtIndex(png, 0, nil))
    let result = try quadrants(frame)
    #expect(result.first == "T" && !result.contains("R"))
    let restored = try Exporter.data(for: alpha.plan, output: .pdf)
    #expect(PDFDocument(data: restored)?.pageCount == 1)
    var pixels = [UInt8](repeating: 255, count: 4 * 7 * 7)
    for row in 1..<6 {
        for column in 1..<6 where column == 1 || column == 5 || row == 1 || row == 5 {
            let p = (row * 7 + column) * 4
            pixels[p] = 20
            pixels[p + 1] = 25
        }
    }
    var remove = PageStyle()
    remove.background = 12
    let removed = try pixels.withUnsafeMutableBytes { try remove.adjust($0, width: 7, height: 7) }
    #expect(removed == 24 && pixels[3] == 0 && pixels[4 * (7 * 3 + 3) + 3] == 255)
}

@Test @MainActor func imageTIFFAllFramesAndAvailableEncodersRoundTrip() throws {
    let output = NSMutableData()
    let dest = try #require(CGImageDestinationCreateWithData(output, UTType.tiff.identifier as CFString, 2, nil))
    for orientation in [1, 2] {
        let input = try #require(CGImageSourceCreateWithData(try orientedJPEG(orientation) as CFData, nil))
        let bitmap = try #require(CGImageSourceCreateImageAtIndex(input, 0, nil))
        CGImageDestinationAddImage(dest, bitmap, [kCGImagePropertyOrientation: orientation] as CFDictionary)
    }
    try #require(CGImageDestinationFinalize(dest))
    let source = try DocumentSource.decode(output as Data, id: 1, name: "multi.tiff")
    #expect(source.count == 2 && source.imageInfo.count == 2)
    let book = try Book(sources: [source])
    for (index, expected) in ["RGBK", "GRKB"].enumerated() {
        let frame = try Exporter.raster(book.plan.individualPage(index), scale: 1, opaque: true)
        #expect(try quadrants(frame) == expected)
    }
    for format in RasterFormat.allCases where format.available {
        let request = RasterRequest(size: CGSize(width: 174, height: 110), quality: 0.88, dpi: 220)
        let bytes = try Exporter.data(for: book.plan, output: .image(1, format, request))
        let file = try #require(CGImageSourceCreateWithData(bytes as CFData, nil))
        let frame = try #require(CGImageSourceCreateImageAtIndex(file, 0, nil))
        #expect(CGImageSourceGetCount(file) == 1 && frame.width == 174 && frame.height == 110)
        #expect(try quadrants(frame) == "GRKB")
        let actual = try #require(CGImageSourceGetType(file) as String?)
        #expect(UTType(actual)?.conforms(to: format.type) == true)
    }
}
