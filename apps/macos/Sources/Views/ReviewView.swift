import SwiftUI

struct ReviewView: View {
    @ObservedObject var model: Workspace
    @State private var maximumMB = 5

    var body: some View {
        if let result = model.review {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    let fits = result.bytes <= maximumMB * 1_000_000
                    VStack(alignment: .leading, spacing: 4) {
                        Text(ByteCountFormatter.string(fromByteCount: Int64(result.bytes), countStyle: .decimal))
                            .font(.title2.weight(.medium))
                        Text("\(model.pages.count) 页 · \(result.bytes.formatted()) 字节")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Picker("大小上限", selection: $maximumMB) {
                        ForEach([1, 2, 5, 10, 20, 50], id: \.self) { size in
                            Text("\(size) MB").tag(size)
                        }
                    }.controlSize(.small)
                    Label(
                        fits ? "符合大小要求" : "超出大小上限",
                        systemImage: fits ? "checkmark.circle" : "exclamationmark.triangle"
                    )
                    .foregroundStyle(fits ? Color.green : Color.orange)
                    Divider()
                    Text("同一来源页").font(.headline)
                    if result.repeated.isEmpty {
                        Text("未发现重复使用的页面。").foregroundStyle(.secondary)
                    } else {
                        ForEach(result.repeated.prefix(50), id: \.again) { pair in
                            HStack {
                                Button("第 \(pair.first + 1) 页") { model.go(pair.first) }
                                Image(systemName: "arrow.left.arrow.right").foregroundStyle(.secondary)
                                Button("第 \(pair.again + 1) 页") { model.go(pair.again) }
                            }
                        }
                        if result.repeated.count > 50 { Text("仅显示前 50 组").font(.caption) }
                    }
                    Text("检查页面副本和重复导入的相同文件。旋转、裁剪或高亮后的页面仍会列出。")
                        .font(.caption).foregroundStyle(.secondary)
                    if !result.cropped.isEmpty {
                        Divider()
                        Label("有 \(result.cropped.count) 页已裁剪", systemImage: "crop").font(.headline)
                        Text("PDF 的裁剪区域可被恢复。分享敏感信息前请复核。")
                            .fixedSize(horizontal: false, vertical: true)
                        Button("查看第一处") { if let i = result.cropped.first { model.go(i) } }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).buttonStyle(.link)
            }
            Divider()
            Button("导出 PDF 副本…") { model.controller?.perform(.export) }
                .frame(maxWidth: .infinity).buttonStyle(.borderedProminent).disabled(model.isBusy)
        } else if !model.isBusy {
            Text("页面已更改，请重新检查。").foregroundStyle(.secondary)
            Button("重新检查") { model.inspectExport() }
        }
    }
}
