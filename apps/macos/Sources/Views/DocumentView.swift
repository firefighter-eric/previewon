import PDFKit
import PreviewOnKernel
import SwiftUI

struct DocumentView: View {
    @ObservedObject var model: Workspace

    var body: some View {
        HSplitView {
            if model.sidebar && !model.overview {
                SidebarView(model: model).disabled(model.cropMode || model.isBusy)
            }
            VStack(spacing: 0) {
                if model.markup.visible && !model.overview {
                    MarkupBar(model: model)
                    Divider()
                }
                if model.searchVisible {
                    FindBar(model: model, search: model.search)
                    Divider()
                }
                if let reason = model.source?.restriction {
                    Label("\(reason.rawValue) · 仅供查看", systemImage: "lock")
                        .font(.callout).foregroundStyle(.secondary)
                        .padding(.vertical, 7).frame(maxWidth: .infinity).background(.bar)
                }
                ZStack {
                    DocumentCanvas(reader: model.reader)
                    if model.markup.visible && model.markup.tool != .pointer && !model.overview {
                        MarkupCanvas(model: model)
                    }
                    if model.overview { PageOverview(model: model) }
                    if model.cropMode { CropLayer(model: model) }
                    if let notice = model.notice {
                        VStack {
                            Spacer()
                            Text(notice).font(.callout.weight(.medium)).multilineTextAlignment(.center)
                                .padding(.vertical, 9).padding(.horizontal, 15)
                                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 13))
                                .shadow(color: .black.opacity(0.08), radius: 5, y: 2)
                        }.padding(16).allowsHitTesting(false)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                if model.cropMode { CropBar(model: model) } else { StatusBar(model: model) }
            }.frame(minWidth: 300, maxWidth: .infinity, maxHeight: .infinity)
            if let panel = model.inspector { InspectorView(model: model, panel: panel) }
        }
        .sheet(item: $model.imageDraft) { draft in ImageAdjustments(model: model, draft: draft) }
        .sheet(item: $model.textDraft) { draft in MarkTextEditor(model: model, draft: draft) }
    }
}

private struct StatusBar: View {
    @ObservedObject var model: Workspace
    @State private var number = ""
    @State private var percent = ""

    var body: some View {
        HStack(spacing: 12) {
            button(.undo, "arrow.uturn.backward")
            button(.redo, "arrow.uturn.forward")
            Spacer(minLength: 2)
            button(.previous, "chevron.left")
            Button {
                model.pageEntryVisible.toggle()
            } label: {
                Text("\(model.index + 1) / \(model.pages.count)")
                    .font(.system(size: 12, weight: .medium)).monospacedDigit().padding(.horizontal, 2)
            }
            .help("前往页面").accessibilityLabel("第 \(model.index + 1) 页，共 \(model.pages.count) 页")
            .popover(isPresented: $model.pageEntryVisible) {
                HStack {
                    TextField("页码", text: $number).frame(width: 64)
                        .onSubmit { jump() }
                    Button("前往") { jump() }.keyboardShortcut(.defaultAction)
                        .disabled(!(1...max(1, model.pages.count)).contains(Int(number) ?? 0))
                }.padding().onAppear { number = String(model.index + 1) }
            }
            button(.next, "chevron.right")
            Spacer(minLength: 2)
            Menu {
                Button("自定比例…") { model.zoomEntryVisible = true }
                Button("适合窗口") { model.zoom() }
                Button("适合宽度") { model.fitWidth() }
                Divider()
                ForEach([25, 50, 75, 100, 125, 150, 200, 400], id: \.self) { scale in
                    Button("\(scale)%") { model.zoom(Double(scale) / 100) }
                }
            } label: {
                Text("\(Int((model.scale * 100).rounded()))%").monospacedDigit()
            }.menuStyle(.borderlessButton).fixedSize().help("缩放比例")
                .popover(isPresented: $model.zoomEntryVisible) {
                    HStack {
                        TextField("2–2000", text: $percent).frame(width: 64).onSubmit { applyZoom() }
                        Text("%")
                        Button("缩放") { applyZoom() }.keyboardShortcut(.defaultAction).disabled(
                            !(2...2000).contains(Int(percent) ?? 0))
                    }.padding().onAppear { percent = String(Int((model.scale * 100).rounded())) }
                }
            if model.canEdit {
                Button {
                    model.inspectExport()
                } label: {
                    Label("检查", systemImage: "checklist").font(.callout)
                }.help("导出前检查  ⇧⌘E")
            }
            button(.info, "info.circle")
        }
        .buttonStyle(.borderless).foregroundStyle(.secondary)
        .padding(.horizontal, 14).frame(height: 36).background(.bar)
    }

    private func applyZoom() {
        guard let n = Int(percent), (2...2000).contains(n) else { return }
        model.zoom(Double(n) / 100)
        model.zoomEntryVisible = false
    }

    private func jump() {
        guard let n = Int(number), n > 0, n <= model.pages.count else { return }
        model.go(n - 1)
        model.pageEntryVisible = false
    }

    private func button(_ action: Command, _ symbol: String) -> some View {
        Button {
            model.controller?.perform(action)
        } label: {
            Image(systemName: symbol).frame(width: 16, height: 22)
        }
        .help(action.title).accessibilityLabel(action.title).disabled(model.controller?.enabled(action) != true)
    }
}

private struct FindBar: View {
    @ObservedObject var model: Workspace
    @ObservedObject var search: SearchState
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 10) {
            Menu {
                Toggle("区分大小写", isOn: $search.options.exactCase)
                Toggle("匹配完整词语", isOn: $search.options.wholeWords)
                Divider()
                Toggle("匹配较多的页面优先", isOn: $search.options.byFrequency)
            } label: {
                Image(systemName: "magnifyingglass")
            }.menuStyle(.borderlessButton).fixedSize().help("查找选项").accessibilityLabel("查找选项")
            TextField("在文档中查找", text: $search.query)
                .textFieldStyle(.plain).focused($focused)
                .onSubmit {
                    search.advance(1)
                    model.revealSearchResult()
                }
                .onExitCommand { model.closeSearch() }
                .onChange(of: search.query) { _, _ in
                    model.reader.clearSelection()
                    if let plan = model.book?.plan { search.start(in: plan) }
                }
            if search.running {
                ProgressView().controlSize(.small)
            } else if !search.query.isEmpty {
                Text(
                    search.error
                        ?? (search.hits.isEmpty
                            ? "无结果"
                            : "\(search.position + 1) / \(search.hits.count)\(search.hits.count >= SearchState.limit ? "+" : "")")
                )
                .foregroundStyle(.secondary).font(.caption).monospacedDigit()
            }
            Button {
                search.advance(-1)
                model.revealSearchResult()
            } label: {
                Image(systemName: "chevron.up")
            }.disabled(search.hits.isEmpty).help("上一处")
            Button {
                search.advance(1)
                model.revealSearchResult()
            } label: {
                Image(systemName: "chevron.down")
            }.disabled(search.hits.isEmpty).help("下一处")
            Button("完成") { model.closeSearch() }
        }
        .buttonStyle(.borderless).padding(.horizontal, 14).frame(height: 40).background(.bar)
        .onAppear { focused = true }
        .onChange(of: model.focusRequest) { _, _ in focused = true }
        .onChange(of: search.options) { _, _ in
            model.reader.clearSelection()
            if let plan = model.book?.plan { search.start(in: plan) }
        }
        .onChange(of: search.hits) { _, _ in model.revealSearchResult() }
    }
}

private struct CropLayer: View {
    @ObservedObject var model: Workspace

    var body: some View {
        GeometryReader { proxy in
            let area = CGRect(origin: .zero, size: proxy.size)
            ZStack(alignment: .topLeading) {
                Path { path in
                    path.addRect(area)
                    if let box = model.cropRect { path.addRect(box) }
                }.fill(.black.opacity(model.cropRect == nil ? 0.12 : 0.42), style: FillStyle(eoFill: true))
                if let box = model.cropRect {
                    Path { path in
                        path.addRect(box)
                        for ratio in [1.0 / 3, 2.0 / 3] {
                            let x = box.minX + ratio * box.width
                            let y = box.minY + ratio * box.height
                            path.move(to: CGPoint(x: x, y: box.minY))
                            path.addLine(to: CGPoint(x: x, y: box.maxY))
                            path.move(to: CGPoint(x: box.minX, y: y))
                            path.addLine(to: CGPoint(x: box.maxX, y: y))
                        }
                    }.stroke(.white, lineWidth: 1).shadow(color: .black, radius: 2)
                }
            }.contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 1).onChanged { drag in
                        guard let page = model.book?.pdf.page(at: model.index) else { return }
                        let raw = CGRect(origin: drag.startLocation, size: drag.translation).standardized
                        let region = raw.intersection(model.reader.pageFrame(page))
                        model.cropRect = region.isEmpty ? nil : region
                    })
        }
    }
}

private struct CropBar: View {
    @ObservedObject var model: Workspace

    var body: some View {
        HStack {
            Text("拖动选取范围").foregroundStyle(.secondary).font(.callout)
            Spacer()
            Button("取消") { model.cancelCrop() }.keyboardShortcut(.cancelAction)
            Button("应用裁剪") { model.finishCrop() }
                .disabled(model.cropRect == nil).keyboardShortcut(.defaultAction)
        }.padding(.horizontal, 12).frame(height: 40).background(.bar)
    }
}
