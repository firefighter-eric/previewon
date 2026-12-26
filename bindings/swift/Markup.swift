import CPreviewOn
import CoreGraphics
import Foundation

public enum MarkKind: UInt32, Sendable, CaseIterable {
    case highlight = 1
    case underline, strikeOut, rectangle, ellipse, line, arrow, ink, text, note, signature, star, polygon
}

public struct Markup: Sendable, Equatable {
    public var kind: MarkKind
    public var bounds: CGRect
    public var color: UInt32
    public var fill: UInt32
    public var traits: UInt32
    public var weight: Double
    public var size: Double
    public var text: String
    public var points: [CGPoint]

    public init(
        kind: MarkKind, bounds: CGRect, color: UInt32, weight: Double = 2, size: Double = 16,
        text: String = "", points: [CGPoint] = [], fill: UInt32 = 0, traits: UInt32 = 0
    ) {
        self.kind = kind
        self.bounds = bounds
        self.color = color
        self.fill = fill
        self.traits = traits
        self.weight = weight
        self.size = size
        self.text = text
        self.points = points
    }
}

public struct PageStyle: Sendable, Equatable {
    public var exposure = 0.0
    public var brightness = 0.0
    public var contrast = 0.0
    public var saturation = 0.0
    public var warmth = 0.0
    public var sharpness = 0.0
    public var flipX = false
    public var flipY = false
    public var bookmarked = false
    public var background: UInt8 = 0

    public init() {}

    init(_ native: POStyle) {
        exposure = native.exposure
        brightness = native.brightness
        contrast = native.contrast
        saturation = native.saturation
        warmth = native.warmth
        sharpness = native.sharpness
        flipX = native.flip_x != 0
        flipY = native.flip_y != 0
        bookmarked = native.bookmarked != 0
        background = native.background
    }

    /// Straight RGBA8 with tightly packed rows in the sRGB color space.
    @discardableResult
    public func adjust(_ bytes: UnsafeMutableRawBufferPointer, width: Int, height: Int) throws -> Int {
        guard let length = UInt32(exactly: bytes.count), let w = UInt32(exactly: width),
            let h = UInt32(exactly: height)
        else { throw KernelError(-4) }
        var settings = native
        let value = po_adjust_rgba(bytes.bindMemory(to: UInt8.self).baseAddress, length, w, h, &settings)
        if value < 0 { throw KernelError(value) }
        return Int(value)
    }

    var native: POStyle {
        POStyle(
            exposure: exposure, brightness: brightness, contrast: contrast, saturation: saturation,
            warmth: warmth, sharpness: sharpness, flip_x: flipX ? 1 : 0, flip_y: flipY ? 1 : 0,
            bookmarked: bookmarked ? 1 : 0, background: background)
    }
}

public struct PageLayer: Sendable, Equatable {
    public let version: UInt32
    public let style: PageStyle
    public let marks: [Markup]
    public static let empty = Self(version: 0, style: PageStyle(), marks: [])

    public static func == (lhs: PageLayer, rhs: PageLayer) -> Bool {
        lhs.version == rhs.version && lhs.style == rhs.style && lhs.marks == rhs.marks
    }
}

extension Kernel {
    func readLayer(_ version: UInt32, at index: UInt32) throws -> PageLayer {
        var style = POStyle()
        let count = try check(po_page_style(handle, index, &style))
        var marks: [Markup] = []
        marks.reserveCapacity(count)
        for n in 0..<count {
            var value = POMark()
            try check(po_get_mark(handle, index, UInt32(n), &value))
            guard let kind = MarkKind(rawValue: value.kind) else { throw KernelError(-10) }
            // Borrowed pointers never escape this synchronous read.
            let text = String(
                decoding: UnsafeBufferPointer(start: value.text, count: Int(value.text_count)), as: UTF8.self)
            let points = UnsafeBufferPointer(start: value.points, count: Int(value.point_count)).map {
                CGPoint(x: $0.x, y: $0.y)
            }
            marks.append(
                Markup(
                    kind: kind, bounds: CGRect(value.bounds), color: value.color, weight: value.weight,
                    size: value.size,
                    text: text, points: points, fill: value.fill, traits: value.traits))
        }
        return PageLayer(version: version, style: PageStyle(style), marks: marks)
    }

    func splice(at index: UInt32, first: Int, remove: Int, insert: [Markup]) throws -> Int {
        guard let start = UInt32(exactly: first), let length = UInt32(exactly: remove) else {
            throw KernelError(-5)
        }
        guard insert.count <= 2048 else { throw KernelError(-4) }
        var utf8: [UInt8] = []
        var vertices: [POPoint] = []
        for item in insert {
            guard item.text.utf8.count <= 8192, item.points.count <= 16_384,
                utf8.count + item.text.utf8.count <= 524_288,
                vertices.count + item.points.count <= 262_144
            else { throw KernelError(-4) }
            utf8.append(contentsOf: item.text.utf8)
            vertices.append(contentsOf: item.points.map { POPoint(x: $0.x, y: $0.y) })
        }
        return try utf8.withUnsafeBufferPointer { text in
            try vertices.withUnsafeBufferPointer { points in
                var t = 0
                var p = 0
                let headers = insert.map { item in
                    defer {
                        t += item.text.utf8.count
                        p += item.points.count
                    }
                    return POMark(
                        bounds: item.bounds.native, weight: item.weight, size: item.size, kind: item.kind.rawValue,
                        color: item.color, text_count: UInt32(item.text.utf8.count),
                        point_count: UInt32(item.points.count),
                        text: item.text.isEmpty ? nil : text.baseAddress?.advanced(by: t),
                        points: item.points.isEmpty ? nil : points.baseAddress?.advanced(by: p), fill: item.fill,
                        traits: item.traits)
                }
                return try check(po_splice_marks(handle, index, start, length, headers, UInt32(headers.count)))
            }
        }
    }
}
