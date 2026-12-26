import AppKit
import PDFKit
import SwiftUI

struct PageOverview: View {
    @ObservedObject var model: Workspace

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("页面总览").font(.headline)
                Text("已选 \(model.selection.indices.count) 页").foregroundStyle(.secondary)
                Spacer()
                Button("全选") { model.selectAllPages() }.buttonStyle(.borderless)
                Button("完成") { model.toggleOverview() }.buttonStyle(.borderedProminent)
            }.padding(.horizontal, 18).frame(height: 44).background(.bar)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 154), spacing: 14)], spacing: 16) {
                        ForEach(Array(model.pages.enumerated()), id: \.element.id) { index, page in
                            if let source = model.book?.plan.sources[page.source] {
                                let active = model.selection.indices.contains(index)
                                VStack(spacing: 8) {
                                    ThumbnailView(page: page, source: source, cache: model.thumbnails)
                                        .frame(height: 152)
                                    Text("\(index+1)").font(.callout.weight(.medium)).monospacedDigit()
                                        .foregroundStyle(active ? .white : Color.secondary)
                                        .padding(.horizontal, 8).padding(.vertical, 2)
                                        .background(active ? Color.accentColor : .clear, in: Capsule())
                                }.frame(maxWidth: .infinity).padding(.vertical, 12)
                                    .background(
                                        active ? Color.accentColor.opacity(0.13) : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 12)
                                    )
                                    .contentShape(Rectangle())
                                    .onTapGesture(count: 2) { model.openPage(index) }
                                    .onTapGesture { model.selectPage(index) }
                                    .contextMenu { PageMenu(model: model, index: index) }
                                    .help("双击打开第 \(index+1) 页")
                                    .accessibilityElement(children: .ignore)
                                    .accessibilityLabel("第 \(index+1) 页")
                                    .accessibilityAddTraits(.isButton)
                                    .accessibilityAddTraits(active ? .isSelected : [])
                                    .accessibilityAction { model.openPage(index) }
                                    .id(page.id)
                            }
                        }
                    }.padding(20)
                }.onChange(of: model.current?.id, initial: true) { _, id in
                    if let id { proxy.scrollTo(id) }
                }
            }
        }.background(Color(nsColor: .underPageBackgroundColor))
    }
}

struct DirectoryList: View {
    @ObservedObject var model: Workspace
    let mode: SidebarMode
    @State private var entries: [DirectoryEntry] = []
    @State private var failure: String?
    @State private var running = true
    @State private var located: Int?

    var body: some View {
        Group {
            if running {
                ProgressView().controlSize(.small)
            } else if entries.isEmpty {
                Text(
                    failure
                        ?? (mode == .outline ? "文档没有目录" : mode == .bookmarks ? "按 ⌘D 添加书签，导出后可在目录中查看。" : "暂无高亮或备注")
                )
                .multilineTextAlignment(.center).font(.callout).foregroundStyle(.secondary).padding()
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(entries.indices, id: \.self) { i in
                            let entry = entries[i]
                            Button {
                                located = i
                                model.openPage(entry.page)
                                if let page = model.book?.pdf.page(at: entry.page) {
                                    if let rect = entry.bounds {
                                        model.reader.locate(rect, on: page)
                                    } else if let point = entry.point, page.bounds(for: .cropBox).contains(point) {
                                        model.reader.go(to: PDFDestination(page: page, at: point))
                                    }
                                }
                            } label: {
                                HStack(alignment: .firstTextBaseline) {
                                    Text(entry.title).multilineTextAlignment(.leading).lineLimit(4)
                                        .padding(.leading, CGFloat(min(3, entry.depth)) * 10)
                                    Spacer(minLength: 4)
                                    Text("\(entry.page+1)").monospacedDigit().foregroundStyle(.secondary)
                                }.padding(.horizontal, 9).padding(.vertical, 8).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                                .background(
                                    model.index == entry.page && (mode == .outline || located == i)
                                        ? Color.accentColor.opacity(0.16) : .clear,
                                    in: RoundedRectangle(cornerRadius: 8))
                        }
                    }.padding(.horizontal, 8)
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .task(id: "\(model.revision)-\(mode.rawValue)") {
                guard let plan = model.book?.plan else { return }
                running = true
                failure = nil
                located = nil
                let worker = Task.detached(priority: .userInitiated) { try plan.directory(mode) }
                do {
                    let value = try await withTaskCancellationHandler {
                        try await worker.value
                    } onCancel: {
                        worker.cancel()
                    }
                    guard !Task.isCancelled else { return }
                    entries = value
                } catch {
                    guard !Task.isCancelled else { return }
                    entries = []
                    failure = message(for: error)
                }
                running = false
            }
    }
}

struct SearchResults: View {
    @ObservedObject var model: Workspace
    @ObservedObject var search: SearchState

    var body: some View {
        Group {
            if search.hits.isEmpty {
                Text(search.error ?? (search.running ? "正在查找…" : search.query.isEmpty ? "输入要查找的文字" : "未找到匹配项"))
                    .multilineTextAlignment(.center).font(.callout).foregroundStyle(.secondary).padding()
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(search.hits.indices, id: \.self) { i in
                                let hit = search.hits[i]
                                Button {
                                    search.select(i)
                                    model.revealSearchResult()
                                } label: {
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text("第 \(hit.page + 1) 页").font(.caption.weight(.medium)).foregroundStyle(
                                            .secondary)
                                        Text(
                                            "\(hit.before)\(Text(hit.term).bold().foregroundColor(.accentColor))\(hit.after)"
                                        )
                                        .font(.callout).lineLimit(5).multilineTextAlignment(.leading)
                                    }.frame(maxWidth: .infinity, alignment: .leading).padding(9).contentShape(
                                        Rectangle())
                                }.buttonStyle(.plain)
                                    .background(
                                        i == search.position ? Color.accentColor.opacity(0.14) : .clear,
                                        in: RoundedRectangle(cornerRadius: 8)
                                    )
                                    .id(i)
                            }
                        }.padding(.horizontal, 8)
                    }.onChange(of: search.position) { _, i in proxy.scrollTo(i) }
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
