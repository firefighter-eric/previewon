import PDFKit
import SwiftUI

struct InspectorView: View {
    @ObservedObject var model: Workspace
    let panel: Workspace.Inspector

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Group {
                    switch panel {
                    case .info: Label("页面信息", systemImage: "info.circle")
                    case .text: Label("提取文字", systemImage: "text.viewfinder")
                    case .review: Label("导出前检查", systemImage: "checklist")
                    }
                }.font(.headline)
                Spacer()
                Button {
                    model.show(nil)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.borderless).accessibilityLabel("关闭侧栏").foregroundStyle(.secondary)
            }
            switch panel {
            case .info: details
            case .text: recognizedText
            case .review: ReviewView(model: model)
            }
        }
        .padding(16).frame(
            minWidth: 210, idealWidth: 272, maxWidth: 360, maxHeight: .infinity, alignment: .topLeading
        )
        .background(.regularMaterial)
    }

    @ViewBuilder private var details: some View {
        if let source = model.source, let entry = model.current, let page = model.book?.pdf.page(at: model.index) {
            let rect = page.bounds(for: .cropBox)
            let sideways = page.rotation % 180 != 0
            let width = sideways ? rect.height : rect.width
            let height = sideways ? rect.width : rect.height
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    field("来源文件", source.name)
                    field("格式", source.format)
                    field(
                        "原始大小",
                        ByteCountFormatter.string(fromByteCount: Int64(source.inputSize), countStyle: .file))
                    field("来源页码", "\(entry.offset + 1) / \(source.count)")
                    Divider()
                    field(
                        "当前尺寸",
                        "\(Double(width).formatted(.number.precision(.fractionLength(0...1)))) × \(Double(height).formatted(.number.precision(.fractionLength(0...1)))) \(source.isImage ? "px" : "pt")"
                    )
                    field("旋转", "\(page.rotation)°")
                    if source.imageInfo.indices.contains(entry.offset) {
                        let image = source.imageInfo[entry.offset]
                        Divider()
                        field("原图像素", "\(image.width) × \(image.height) px")
                        if let dpi = image.dpi {
                            field("分辨率", "\(dpi.formatted(.number.precision(.fractionLength(0...1)))) dpi")
                        }
                        if let mode = image.mode {
                            let detail = image.depth.map { " · \($0) 位" } ?? ""
                            field("颜色", mode + detail + (image.alpha ? " · 有透明通道" : ""))
                        }
                        if let profile = image.profile { field("原始色彩描述文件", profile) }
                        if let camera = image.camera { field("相机", camera) }
                        if let captured = image.captured { field("拍摄日期", captured) }
                        if image.hasLocation { field("位置信息", "原图包含位置，导出图片时不保留。") }
                    }
                    if model.canEdit { Button("导出前检查") { model.inspectExport() } }
                    if let reason = source.restriction { field("查看限制", reason.rawValue) }
                    if entry.crop != .init(x: 0, y: 0, width: 1, height: 1) {
                        Button("恢复原始范围") { model.controller?.perform(.resetCrop) }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func field(_ key: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(key).foregroundStyle(.secondary).font(.caption)
            Text(value).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var recognizedText: some View {
        HStack {
            Text("第 \(model.index + 1) 页")
            if let result = model.recognition {
                Spacer()
                Text(result.method)
            }
        }.font(.caption).foregroundStyle(.secondary)
        if let result = model.recognition {
            if !result.lines.isEmpty {
                Text("点选一行，在原页中核对。").foregroundStyle(.secondary).font(.callout)
            }
            ScrollView {
                if result.lines.isEmpty {
                    Text(result.body).textSelection(.enabled).lineSpacing(4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(result.lines.indices, id: \.self) { i in
                            let line = result.lines[i]
                            let selected = model.locatedLine == i
                            Button {
                                model.locateLine(i)
                            } label: {
                                Text(line.text)
                                    .lineSpacing(3).multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .padding(6).frame(maxWidth: .infinity, alignment: .leading)
                                    .background(
                                        selected ? Color.accentColor.opacity(0.13) : .clear,
                                        in: RoundedRectangle(cornerRadius: 6)
                                    )
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).disabled(model.cropMode || model.isBusy)
                            .accessibilityHint("在原页中定位").accessibilityAddTraits(selected ? .isSelected : [])
                            .contextMenu { Button("拷贝本行") { copy(line.text, notice: "已拷贝本行文字") } }
                        }
                    }
                }
            }.frame(maxHeight: .infinity)
            if let line = model.locatedLine, result.lines.indices.contains(line) {
                HStack {
                    Button("拷贝本行") { copy(result.lines[line].text, notice: "已拷贝本行文字") }
                    Spacer()
                    Button("高亮本行") { model.highlightLocatedLine() }
                        .disabled(!model.canEdit || model.cropMode)
                }
            }
        } else if model.recognizing {
            ProgressView("正在提取文字…").controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Text(model.recognitionError ?? "未找到文本").foregroundStyle(.secondary)
            Spacer()
        }
        Divider()
        HStack {
            Button("重新识别") { model.updateInspector(forceOCR: true) }.disabled(model.recognizing)
            Spacer()
            Button("拷贝文字") {
                guard let text = model.recognition?.body else { return }
                copy(text, notice: "已拷贝本页文字")
            }.disabled(model.recognition == nil).buttonStyle(.borderedProminent)
        }
    }

    private func copy(_ text: String, notice: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        model.notify(notice)
    }
}
