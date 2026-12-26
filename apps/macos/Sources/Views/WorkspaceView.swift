import AppKit
import SwiftUI

struct WorkspaceView: View {
    @ObservedObject var model: Workspace
    @State private var targeted = false

    var body: some View {
        ZStack {
            if model.book == nil {
                WelcomeView(model: model)
            } else {
                DocumentView(model: model)
            }
            if targeted {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.accentColor, lineWidth: 3)
                    .background(Color.accentColor.opacity(0.08))
                    .padding(6)
                    .allowsHitTesting(false)
            }
            if let busy = model.busy {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(busy)
                }
                .padding(.horizontal, 18).padding(.vertical, 12)
                .background(.regularMaterial, in: Capsule())
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .dropDestination(for: URL.self) { urls, _ in
            model.accept(urls)
        } isTargeted: {
            targeted = $0
        }
        .alert(
            "无法完成操作",
            isPresented: Binding(
                get: { model.error != nil },
                set: { if !$0 { model.error = nil } })
        ) {
            Button("好", role: .cancel) { model.error = nil }
        } message: {
            Text(model.error ?? "")
        }
    }
}

struct WelcomeView: View {
    @ObservedObject var model: Workspace

    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable().interpolation(.high).frame(width: 120, height: 120)
            Text("PreviewOn").font(.system(size: 36, weight: .bold, design: .rounded))
            Text("将 PDF 或图片拖到这里，开始查看与整理。")
                .foregroundStyle(.secondary).font(.system(size: 14)).padding(.top, 10)
            Button {
                (NSApp.delegate as? AppDelegate)?.openFiles(nil)
            } label: {
                Label("打开文件…", systemImage: "folder").frame(width: 152)
            }
            .controlSize(.large).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            .padding(.top, 28)
            Button("打开示例文档") { model.openExample() }
                .buttonStyle(.link).padding(.top, 14)
        }.disabled(model.isBusy)
    }
}
