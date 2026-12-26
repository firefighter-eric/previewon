// Original vector artwork for the app icon and a four-page, selectable PDF.
// Only system graphics and fonts are used. Run through build_and_run.sh.
import AppKit
import CoreText
import ImageIO
import PDFKit
import UniformTypeIdentifiers

let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ rgb: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
        srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
        blue: CGFloat(rgb & 255) / 255, alpha: alpha)
}

func rounded(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func gradient(_ c: CGContext, _ rect: CGRect, _ colors: [UInt32]) {
    c.saveGState()
    c.clip(to: rect)
    let gradient = CGGradient(colorsSpace: space, colors: colors.map { color($0) } as CFArray, locations: nil)!
    c.drawLinearGradient(
        gradient, start: CGPoint(x: rect.minX, y: rect.minY),
        end: CGPoint(x: rect.minX, y: rect.maxY), options: [])
    c.restoreGState()
}

func lake(_ c: CGContext, _ area: CGRect, _ scene: Int, icon: Bool = false) {
    c.saveGState()
    c.clip(to: area)
    c.translateBy(x: area.minX, y: area.minY)
    c.scaleBy(x: area.width / 800, y: area.height / 560)
    let palettes: [[UInt32]] = [
        [0xffc985, 0xf78d73, 0x7e80bc, 0x513e72, 0x414170, 0x1c3553, 0x102846, 0x091d35],
        [0xf6ebc8, 0x9cd5d1, 0x3b9ab4, 0x76aab1, 0x448697, 0x20576b, 0x133749, 0x082733],
        [0xffc7a7, 0xe59480, 0xa55c6b, 0xcf7771, 0xac6165, 0x773e55, 0x442e47, 0x2b2334],
        [0xb0e7f7, 0x5998dc, 0x1549ae, 0x4d9ce7, 0x256cd0, 0x134b99, 0x143779, 0x092459],
    ]
    let p = palettes[scene % 4]
    let horizon: CGFloat = 148
    gradient(c, CGRect(x: 0, y: horizon, width: 800, height: 560 - horizon), Array(p.prefix(3)))
    let sun = CGPoint(x: icon ? 544 : 576, y: icon ? 378 : 324)
    let r: CGFloat = icon ? 75 : 54
    c.setFillColor(color(scene == 3 ? 0xfff6cf : 0xffebae))
    let ry = r * (area.width / 800) / (area.height / 560)
    c.fillEllipse(in: CGRect(x: sun.x - r, y: sun.y - ry, width: 2 * r, height: 2 * ry))
    for i in 0...4 {
        let layer = CGFloat(i)
        c.setFillColor(color(p[3 + i]))
        c.beginPath()
        c.move(to: .init(x: 0, y: horizon - 1))
        let step = icon ? 8 : 2
        for n in stride(from: 0, through: 800, by: step) {
            let x = CGFloat(n)
            let t = x / 800
            let phase = layer * 4.57 + CGFloat(scene) * 0.75
            let distance = abs(t - 0.67)
            let peak = 46 * sin(11 * t + phase) + 20 * sin(23 * t + phase * 1.8)
            let small = 4 * cos(t * 106 + phase) + 2.2 * sin(t * 233 + phase) + 1.1 * sin(t * 749 + phase)
            let y = max(horizon, 172 - 36 * layer + distance * 195 + peak + small)
            c.addLine(to: CGPoint(x: x, y: y))
        }
        c.addLine(to: .init(x: 800, y: horizon - 1))
        c.closePath()
        c.fillPath()
    }
    gradient(c, CGRect(x: 0, y: 0, width: 800, height: horizon), [p[6], p[4], p[1]])
    for i in 0..<(icon ? 12 : 165) {
        let t = CGFloat(i) / (icon ? 12 : 165)
        let w = (1 - t) * 54 + 12 * sin(t * 90) + 18
        let x = sun.x + 0.44 * w * sin(t * 480)
        c.setFillColor(color(0xffe6ad, (1 - t) * 0.7))
        c.fill(CGRect(x: x - w / 2, y: (1 - t) * horizon, width: w, height: icon ? 4 : 0.62))
    }
    for sign in [CGFloat(1), -1] {
        c.saveGState()
        if sign < 0 {
            c.translateBy(x: 800, y: 0)
            c.scaleBy(x: -1, y: 1)
        }
        let base = sign == 1 ? CGFloat(475) : 205
        c.setFillColor(color(p[7]))
        c.move(to: .zero)
        c.addLine(to: .init(x: 0, y: 183))
        c.addCurve(
            to: .init(x: base, y: 0), control1: .init(x: base * 0.22, y: 96),
            control2: .init(x: base * 0.72, y: 60))
        c.closePath()
        c.fillPath()
        if !icon {
            for j in 0...80 {
                let t = CGFloat(j) / 80
                let x = t * base * 0.97
                let y = 140 * pow(1 - t, 1.23)
                let h = (27 + 12 * sin(91 * t) + 13 * cos(18 * t)) * (1 - t) + 3
                c.move(to: CGPoint(x: x - 0.16 * h, y: y))
                c.addLine(to: CGPoint(x: x, y: y + h))
                c.addLine(to: CGPoint(x: x + 0.16 * h, y: y))
                c.fillPath()
            }
        }
        c.restoreGState()
    }
    c.restoreGState()
}

func icon(_ dimension: Int, to url: URL) {
    let c = CGContext(
        data: nil, width: dimension, height: dimension, bitsPerComponent: 8,
        bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let scale = CGFloat(dimension) / 1024
    c.scaleBy(x: scale, y: scale)
    let outer = CGRect(x: 100, y: 100, width: 824, height: 824)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -9 * scale), blur: 18 * scale, color: color(0x021330, 0.24))
    c.addPath(rounded(outer, 188))
    c.setFillColor(color(0x1367ed))
    c.fillPath()
    c.restoreGState()
    c.addPath(rounded(outer, 188))
    c.clip()
    gradient(c, outer, [0x183cad, 0x126cf3, 0x4caaff])
    c.addPath(rounded(outer.insetBy(dx: 4, dy: 4), 184))
    c.setStrokeColor(color(0xffffff, 0.34))
    c.setLineWidth(8)
    c.strokePath()
    for (angle, offset) in [(0.16, 32.0), (-0.095, -24.0)] {
        c.saveGState()
        c.translateBy(x: 504, y: 545 + offset)
        c.rotate(by: angle)
        let paper = CGRect(x: -290, y: -216, width: 580, height: 432)
        c.setShadow(offset: CGSize(width: 0, height: -18 * scale), blur: 26 * scale, color: color(0x00194f, 0.48))
        c.addPath(rounded(paper, 51))
        c.setFillColor(color(angle < 0 ? 0xffffff : 0xc3ddff))
        c.fillPath()
        c.setShadow(offset: .zero, blur: 0, color: nil)
        if angle < 0 {
            let canvas = paper.insetBy(dx: 24, dy: 24)
            c.addPath(rounded(canvas, 31))
            c.clip()
            lake(c, canvas, 1, icon: true)
        }
        c.restoreGState()
    }
    c.setLineCap(.round)
    c.setShadow(offset: CGSize(width: 0, height: -10 * scale), blur: 10 * scale, color: color(0x001035, 0.5))
    c.setStrokeColor(color(0xfdfefe))
    c.setLineWidth(64)
    c.move(to: CGPoint(x: 712, y: 313))
    c.addLine(to: CGPoint(x: 798, y: 227))
    c.strokePath()
    let lens = CGRect(x: 482, y: 268, width: 276, height: 276)
    c.setLineWidth(38)
    c.strokeEllipse(in: lens)
    c.setFillColor(color(0xa1f9ff, 0.16))
    c.fillEllipse(in: lens.insetBy(dx: 18, dy: 18))
    let writer = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(writer, c.makeImage()!, nil)
    precondition(CGImageDestinationFinalize(writer))
}

let iconset = output.appendingPathComponent("PreviewOn.iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for multiplier in [1, 2] {
        let name = "icon_\(size)x\(size)" + (multiplier == 1 ? "" : "@2x") + ".png"
        icon(size * multiplier, to: iconset.appendingPathComponent(name))
    }
}

func fieldNotes() {
    var box = CGRect(x: 0, y: 0, width: 800, height: 560)
    let url = output.appendingPathComponent("北境手记.pdf")
    let metadata = [kCGPDFContextTitle: "北境手记", kCGPDFContextCreator: "PreviewOn"]
    let c = CGContext(url as CFURL, mediaBox: &box, metadata as CFDictionary)!
    func text(
        _ string: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ rgb: UInt32,
        font: String = "PingFangSC-Regular", tracking: CGFloat = 0
    ) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: CTFontCreateWithName(font as CFString, size, nil),
            .foregroundColor: color(rgb), .kern: tracking,
        ]
        c.textMatrix = .identity
        c.textPosition = CGPoint(x: x, y: y)
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attributes)), c)
    }
    let captions = [
        ("", "", "", "", ""),
        ("雾过松林", "THE PINE TRAIL", "06:40", "松针上的水珠落在鞋面，石阶一半藏在雾里。", "沿着北岸走过两座木桥，水面忽然开阔起来。"),
        ("暮色入湖", "THE WEST BANK", "17:25", "天边的最后一道光掠过山脊，在水面铺开。", "风停之后，整片湖水只剩下船桨碰水的声音。"),
        ("蓝调时刻", "AFTER SUNSET", "18:10", "湖面比天空先暗下来，远山一点点失去轮廓。", "回头看，来时的小径已经亮起了第一盏灯。"),
    ]
    for i in 0..<4 {
        c.beginPDFPage(nil)
        if i == 0 {
            lake(c, box, 0)
            text("FIELD NOTES    /    01", 48, 493, 12, 0xfff9e9, font: "HelveticaNeue-Medium", tracking: 2.5)
            text("北境手记", 44, 392, 68, 0xfffbef, font: "PingFangSC-Semibold", tracking: 3)
            text("NORTHBOUND", 49, 352, 22, 0xfffbef, font: "HelveticaNeue-Light", tracking: 6)
            text("山、湖泊与光的三次相遇", 49, 50, 15, 0xfff7e9, tracking: 2)
            text("01   /   04", 686, 50, 12, 0xfff7e9, font: "HelveticaNeue-Medium", tracking: 1)
        } else {
            let entry = captions[i]
            let ink: UInt32 = 0x142e3c
            let muted: UInt32 = 0x486574
            c.setFillColor(color(0xfcfaf4))
            c.fill(box)
            text("北境手记     /     NORTHBOUND", 42, 510, 11, muted, tracking: 1.6)
            text("FIELD NOTES", 652, 510, 11, muted, font: "HelveticaNeue-Medium", tracking: 1.6)
            let onRight = i == 2
            let x = CGFloat(onRight ? 435 : 42)
            lake(c, CGRect(x: onRight ? 42 : 398, y: 86, width: 360, height: 386), i)
            text(entry.2, x, 408, 15, muted, font: "Menlo-Regular")
            text(entry.0, x - 2, 327, 44, ink, font: "PingFangSC-Semibold", tracking: 1.5)
            text(entry.1, x, 299, 11, muted, font: "HelveticaNeue-Medium", tracking: 2.4)
            text(entry.3, x, 224, 14, ink)
            text(entry.4, x, 195, 14, ink)
            c.setFillColor(color(muted, 0.31))
            c.fill(CGRect(x: 42, y: 66, width: 716, height: 0.6))
            text("湖岸观察   /   0\(i)", 42, 35, 11, muted, tracking: 1)
            text("0\(i+1)   /   04", 690, 35, 11, ink, font: "HelveticaNeue-Medium", tracking: 1)
        }
        c.endPDFPage()
    }
    c.closePDF()
    let original = PDFDocument(data: try! Data(contentsOf: url))!
    // PDFKit can return unchanged bytes if only the outline of an existing
    // document changes. Insert pages into a fresh tree before writing.
    let document = PDFDocument()
    document.documentAttributes = original.documentAttributes
    for index in captions.indices {
        document.insert(original.page(at: index)!.copy() as! PDFPage, at: index)
    }
    let root = PDFOutline()
    for (index, entry) in captions.enumerated() {
        let node = PDFOutline()
        node.label = index == 0 ? "北境手记" : entry.0
        node.destination = PDFDestination(page: document.page(at: index)!, at: CGPoint(x: 0, y: box.height))
        root.insertChild(node, at: index)
    }
    document.outlineRoot = root
    let bytes = document.dataRepresentation()!
    precondition(PDFDocument(data: bytes)?.outlineRoot?.numberOfChildren == captions.count)
    try! bytes.write(to: url, options: .atomic)
}

fieldNotes()
