import PDFKit
import PreviewOnKernel
import SwiftUI

struct ImageDraft: Identifiable, Sendable {
    let id = UUID()
    let page: Page
    let source: DocumentSource
    let background: Bool
}

struct ImageAdjustments: View {
    @ObservedObject var model: Workspace
    let draft: ImageDraft
    @State private var style: PageStyle
    @State private var preview: CGImage?
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    init(model: Workspace, draft: ImageDraft) {
        self.model = model
        self.draft = draft
        var style = draft.page.layer.style
        if draft.background && style.background == 0 { style.background = 24 }
        self._style = State(initialValue: style)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(draft.background ? "移除背景" : "调整颜色").font(.headline)
            HStack(spacing: 22) {
                ZStack {
                    Rectangle().fill(.quaternary)
                    if let image = preview {
                        let side = draft.page.turns.isMultiple(of: 2)
                        Image(decorative: image, scale: 1)
                            .resizable().interpolation(.high).scaledToFit()
                            .frame(width: side ? 320 : 260, height: side ? 260 : 320)
                            .rotationEffect(.degrees(Double(draft.page.turns) * 90))
                    } else if error == nil {
                        ProgressView().controlSize(.small)
                    }
                }.frame(width: 320, height: 260).clipShape(RoundedRectangle(cornerRadius: 7))
                VStack(alignment: .leading, spacing: 10) {
                    if draft.background {
                        Text("从边缘移除相连的相近色，适合纯色背景。建议导出 PNG 或 TIFF 保留透明区域。").foregroundStyle(.secondary).fixedSize(
                            horizontal: false, vertical: true)
                        row(
                            "容差",
                            Binding(
                                get: { Double(style.background) }, set: { style.background = UInt8($0.rounded()) }),
                            0...150)
                        Button("恢复背景") { style.background = 0 }
                    } else {
                        row("曝光", $style.exposure, -4...4)
                        row("亮度", $style.brightness)
                        row("对比度", $style.contrast)
                        row("饱和度", $style.saturation)
                        row("色温", $style.warmth)
                        row("锐度", $style.sharpness, 0...2)
                        Button("全部复位") {
                            style.exposure = 0
                            style.brightness = 0
                            style.contrast = 0
                            style.saturation = 0
                            style.warmth = 0
                            style.sharpness = 0
                        }
                    }
                }.frame(width: 256)
            }
            HStack {
                if let error { Text(error).foregroundStyle(.red) }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("应用") {
                    dismiss()
                    if model.current?.id == draft.page.id { model.adjust(style) }
                }.keyboardShortcut(.defaultAction).disabled(preview == nil || error != nil)
            }
        }
        .padding(20)
        .task(id: style) {
            let current = style
            let record = draft.page
            let source = draft.source
            do {
                try await Task.sleep(for: .milliseconds(45))
                let job = Task.detached(priority: .userInitiated) {
                    guard let doc = PDFDocument(data: source.data), let page = doc.page(at: record.offset) else {
                        throw DocumentError.invalidPage
                    }
                    let image = try ImageVariants.render(page: page, style: current, edge: 900)
                    let box = CGRect(x: 0, y: 0, width: image.width, height: image.height)
                    let crop = record.crop.expanded(in: box)
                    let area = CGRect(
                        x: crop.minX, y: box.height - crop.maxY, width: crop.width, height: crop.height)
                    return image.cropping(to: area.integral) ?? image
                }
                let image = try await withTaskCancellationHandler {
                    try await job.value
                } onCancel: {
                    job.cancel()
                }
                try Task.checkCancellation()
                self.preview = image
                self.error = nil
            } catch {
                if !Task.isCancelled { self.error = message(for: error) }
            }
        }
    }

    private func row(_ label: String, _ value: Binding<Double>, _ range: ClosedRange<Double> = -1...1) -> some View
    {
        HStack {
            Text(label).frame(width: 46, alignment: .leading)
            Slider(value: value, in: range).accessibilityLabel(label)
            Text(value.wrappedValue, format: .number.precision(.fractionLength(draft.background ? 0 : 2)))
                .monospacedDigit().frame(width: 46, alignment: .trailing)
        }
    }
}
