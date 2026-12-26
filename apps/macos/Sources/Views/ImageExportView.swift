import AppKit
import PDFKit
import SwiftUI

@MainActor
final class ImageExportControls: NSObject, ObservableObject, NSOpenSavePanelDelegate {
    let layout: RasterGeometry
    let defaultEdge: Int
    let maximum: Int

    @Published var width: String
    @Published var height: String
    @Published var dpi: String
    @Published var quality = 0.94
    @Published var locked = true
    let format: RasterFormat

    init(page: PDFPage, isImage: Bool, format: RasterFormat, dpi: Double? = nil) throws {
        let geometry = try RasterGeometry(page: page)
        layout = geometry
        maximum = geometry.maximum
        let suggested = geometry.suggestedEdge(isImage: isImage)
        defaultEdge = suggested
        guard let first = geometry.pixels(longEdge: suggested) else { throw DocumentError.imageSize }
        width = String(Int(first.width))
        height = String(Int(first.height))
        if let dpi, (1...2400).contains(dpi) {
            self.dpi = String(Int(dpi.rounded()))
        } else {
            self.dpi = isImage ? "72" : "144"
        }
        self.format = format
    }

    var longEdge: String {
        get { layout.width >= layout.height ? width : height }
        set {
            locked = true
            update(newValue, horizontal: layout.width >= layout.height)
        }
    }

    func update(_ value: String, horizontal: Bool) {
        if horizontal { width = value } else { height = value }
        guard locked, let n = Int(value), n > 0, n <= DocumentSource.maxDimension else { return }
        let ratio = horizontal ? layout.height / layout.width : layout.width / layout.height
        let other = CGFloat(n) * ratio
        guard other.isFinite, other < CGFloat(Int.max) else {
            if horizontal { height = "" } else { width = "" }
            return
        }
        if horizontal {
            height = String(max(1, Int(other.rounded())))
        } else {
            width = String(max(1, Int(other.rounded())))
        }
    }

    var pixels: CGSize? {
        guard let x = Int(width), let y = Int(height), let dots = Int(dpi), (1...2400).contains(dots) else {
            return nil
        }
        let size = CGSize(width: x, height: y)
        return RasterRequest.supports(size) ? size : nil
    }

    func panel(_ sender: Any, validate url: URL) throws {
        guard pixels != nil else { throw DocumentError.imageSize }
    }

    func configured(_ output: Output) throws -> Output {
        guard let pixels, let dots = Int(dpi), case .image(let index, let format, _) = output else {
            throw DocumentError.imageSize
        }
        return .image(index, format, RasterRequest(size: pixels, quality: quality, dpi: dots))
    }
}

struct ImageExportView: View {
    @ObservedObject var controls: ImageExportControls

    private func dimension(_ name: String, horizontal: Bool) -> some View {
        TextField(
            name,
            text: Binding(
                get: { horizontal ? controls.width : controls.height },
                set: { controls.update($0, horizontal: horizontal) })
        )
        .frame(width: 65).multilineTextAlignment(.trailing).monospacedDigit().accessibilityLabel(name)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("宽度")
                dimension("宽度", horizontal: true)
                Text("×").foregroundStyle(.secondary)
                Text("高度")
                dimension("高度", horizontal: false)
                Text("像素").foregroundStyle(.secondary)
                Spacer()
                Button {
                    controls.locked.toggle()
                    if controls.locked { controls.update(controls.width, horizontal: true) }
                } label: {
                    Image(systemName: controls.locked ? "lock.fill" : "lock.open")
                }.help(controls.locked ? "解除比例锁定" : "保持原始比例")
                    .accessibilityLabel(controls.locked ? "解除比例锁定" : "保持原始比例")
            }
            HStack {
                Text("分辨率")
                TextField("dpi", text: $controls.dpi).frame(width: 54).monospacedDigit()
                    .multilineTextAlignment(.trailing).accessibilityLabel("分辨率")
                Text("像素/英寸").foregroundStyle(.secondary)
                Spacer()
                Menu("常用尺寸") {
                    Button("默认 · \(controls.defaultEdge) px") { controls.longEdge = String(controls.defaultEdge) }
                    Divider()
                    ForEach([640, 1024, 1280, 1920, 2560, 3840], id: \.self) { value in
                        Button("长边 \(value) px") { controls.longEdge = String(value) }
                    }
                }.fixedSize()
            }
            if let size = controls.pixels, let dpi = Double(controls.dpi) {
                let ratio = 2.54 / dpi
                let w = String(format: "%.1f", size.width * ratio)
                let h = String(format: "%.1f", size.height * ratio)
                Text(
                    "\(controls.locked ? "等比缩放" : "自由缩放") · \(w) × \(h) 厘米 · \(controls.format.opaque ? "白色底图" : "保留透明度")"
                )
                .font(.callout).monospacedDigit().foregroundStyle(.secondary)
            } else {
                Text("请检查尺寸和分辨率（1–2400 dpi）。").font(.callout).foregroundStyle(.red)
            }
            if controls.format.lossy {
                HStack {
                    Slider(value: $controls.quality, in: 0.1...1, step: 0.01) {
                        Text("\(controls.format.rawValue) 质量")
                    }
                    Text(controls.quality, format: .percent.precision(.fractionLength(0)))
                        .monospacedDigit().frame(width: 42, alignment: .trailing)
                }
            }
        }.frame(width: 320).padding(.vertical, 10)
    }
}
