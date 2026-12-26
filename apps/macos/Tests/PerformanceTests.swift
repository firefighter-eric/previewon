import AppKit
import Foundation
import ImageIO
import PreviewOnKernel
import Testing
import UniformTypeIdentifiers

@testable import MacWorkspace

/// Repeatable diagnostic, not a pass/fail time threshold. This measures
/// document preparation and the first bitmap, never launch-to-screen time.
@Test(.enabled(if: ProcessInfo.processInfo.environment["PREVIEWON_BENCH"] == "1"))
@MainActor func preparationBenchmarks() throws {
    let clock = ContinuousClock()
    let count = 1_000
    let bytes = try fixturePDF(count)
    let photo = try benchmarkJPEG()
    var measurements: [String: [Double]] = [:]
    func record(_ label: String, _ from: ContinuousClock.Instant, _ to: ContinuousClock.Instant) {
        let duration = from.duration(to: to).components
        measurements[label, default: []].append(
            Double(duration.seconds) * 1000 + Double(duration.attoseconds) / 1e15)
    }
    for _ in 0..<30 {
        try autoreleasepool {
            let start = clock.now
            let source = try DocumentSource.decode(bytes, id: 1, name: "fixture.pdf")
            let book = try Book(sources: [source])
            let opened = clock.now
            let page = try #require(book.pdf.page(at: 0))
            _ = try Exporter.raster(page, scale: 2, opaque: true)
            let read = clock.now
            _ = try book.apply(.right, at: count - 1)
            let rotated = clock.now
            _ = try book.apply(.move(to: 0), at: count - 1)
            let moved = clock.now
            #expect(book.pdf.page(at: 0)?.string?.contains("page 1000") == true)
            record("PDF 1000p / prepare", start, opened)
            record("PDF 1000p / prepare + bitmap", start, read)
            record("PDF 1000p / rotate", read, rotated)
            record("PDF 1000p / move", rotated, moved)
            let begin = clock.now
            let jpeg = try DocumentSource.decode(photo, id: 1, name: "fixture.jpg")
            let album = try Book(sources: [jpeg])
            let decoded = clock.now
            let rendered = try #require(album.pdf.page(at: 0))
            _ = try Exporter.raster(rendered, scale: 1, maxSide: 1600, opaque: true)
            let drawn = clock.now
            record("JPEG 12MP / prepare", begin, decoded)
            record("JPEG 12MP / prepare + bitmap", begin, drawn)
        }
    }
    print("Fixture bytes: PDF \(bytes.count), JPEG \(photo.count)")
    for (key, samples) in measurements.sorted(by: { $0.key < $1.key }) {
        let sorted = samples.sorted()
        print(
            "\(key) (n=30) "
                + String(format: "median %.2f ms, P95 %.2f ms", (sorted[14] + sorted[15]) / 2, sorted[28]))
    }
}

private func benchmarkJPEG() throws -> Data {
    let context = try #require(
        CGContext(
            data: nil, width: 4000, height: 3000, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
    var seed: UInt32 = 37
    for i in 0..<(4000 * 3000) {
        seed = seed &* 1_664_525 &+ 1_013_904_223
        let noise = UInt8(truncatingIfNeeded: seed >> 26)
        pixels[4 * i] = UInt8((i % 4000) / 22) + noise
        pixels[4 * i + 1] = UInt8((i / 4000) / 18) + noise
        pixels[4 * i + 2] = 160 + noise
        pixels[4 * i + 3] = 255
    }
    let image = try #require(context.makeImage())
    let data = NSMutableData()
    let dest = try #require(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(dest, image, nil)
    try #require(CGImageDestinationFinalize(dest))
    return data as Data
}
