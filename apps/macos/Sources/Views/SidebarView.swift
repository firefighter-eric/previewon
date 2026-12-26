import PreviewOnKernel
import SwiftUI

struct SidebarView: View {
    @ObservedObject var model: Workspace
    @State private var drag: PageDrag?
    @State private var frames: [UInt64: CGRect] = [:]
    private static let space = "PreviewOn.thumbnails"

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Menu {
                    ForEach(SidebarMode.allCases, id: \.self) { mode in
                        Button {
                            model.revealSidebar(mode)
                        } label: {
                            Label(mode.rawValue, systemImage: mode.icon)
                        }
                    }
                    Divider()
                    Button("页面总览") { model.toggleOverview() }
                } label: {
                    Text(model.sidebarMode.rawValue).font(.subheadline.weight(.semibold))
                }.menuStyle(.borderlessButton).fixedSize().accessibilityLabel("边栏内容")
                Spacer()
                Button {
                    model.controller?.perform(.insert)
                } label: {
                    Image(systemName: "plus").frame(width: 20, height: 20)
                }
                .buttonStyle(.borderless).disabled(!model.canEdit)
                .help("在当前页之后插入文件").accessibilityLabel("插入文件")
            }.padding(.horizontal, 14).frame(height: 36)
            switch model.sidebarMode {
            case .thumbnails:
                GeometryReader { viewport in
                    ScrollViewReader { proxy in
                        thumbnails(viewport.size, proxy)
                    }
                }
                Divider()
                HStack(spacing: 12) {
                    control(.earlier, "chevron.up")
                    control(.later, "chevron.down")
                    Spacer()
                    control(.duplicate, "plus.square.on.square")
                    control(.remove, "trash")
                }.padding(.horizontal, 14).frame(height: 36)
            case .results: SearchResults(model: model, search: model.search)
            case .outline, .annotations, .bookmarks: DirectoryList(model: model, mode: model.sidebarMode)
            }
        }
        .background(.regularMaterial)
        .frame(
            minWidth: 148, idealWidth: model.sidebarMode == .thumbnails ? 174 : 228,
            maxWidth: model.sidebarMode == .thumbnails ? 200 : 268
        )
        .layoutPriority(1)
    }

    private func thumbnails(_ size: CGSize, _ proxy: ScrollViewProxy) -> some View {
        let target = drag?.target(in: frames, size: size)
        let step = drag?.scrollStep(in: size) ?? 0
        return ScrollView {
            LazyVStack(spacing: 8) {
                ForEach(Array(model.pages.enumerated()), id: \.element.id) { i, page in
                    if let source = model.book?.plan.sources[page.source] {
                        row(i, page, source)
                            .opacity(drag?.source == page.id ? 0.55 : 1)
                            .overlay {
                                if target == page.id {
                                    RoundedRectangle(cornerRadius: 10).strokeBorder(
                                        Color.accentColor, lineWidth: 2)
                                }
                            }
                            .background {
                                GeometryReader { cell in
                                    Color.clear.preference(
                                        key: ThumbnailFrames.self,
                                        value: [page.id: cell.frame(in: .named(Self.space))])
                                }
                            }.id(page.id)
                    }
                }
            }.padding(.horizontal, 9).padding(.bottom, 12)
        }
        .coordinateSpace(name: Self.space)
        .onPreferenceChange(ThumbnailFrames.self) { frames = $0 }
        .highPriorityGesture(reorder(in: size))
        .onDisappear { drag = nil }
        .onChange(of: model.current?.id, initial: true) { _, id in
            if let id { proxy.scrollTo(id) }
        }
        .task(id: step) {
            guard step != 0 else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(280)) } catch { return }
                guard let id = drag?.target(in: frames, size: size),
                    let i = model.pages.firstIndex(where: { $0.id == id }),
                    model.pages.indices.contains(i + step)
                else { return }
                proxy.scrollTo(model.pages[i + step].id, anchor: step > 0 ? .bottom : .top)
            }
        }
    }

    // Reordering stays inside this window. No page identifier leaves the app
    // through the pasteboard, and file drops remain available on the parent.
    private func reorder(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .named(Self.space))
            .onChanged { event in
                guard model.canEdit, !model.cropMode,
                    let id = drag?.source ?? frames.first(where: { $0.value.contains(event.startLocation) })?.key
                else { return }
                drag = PageDrag(source: id, location: event.location)
            }
            .onEnded { event in
                defer { self.drag = nil }
                guard model.canEdit, !model.cropMode, var drag else { return }
                drag.location = event.location
                guard let id = drag.target(in: frames, size: size), id != drag.source,
                    let from = model.pages.firstIndex(where: { $0.id == drag.source }),
                    let to = model.pages.firstIndex(where: { $0.id == id })
                else { return }
                model.movePage(from: from, to: to)
            }
    }

    private func control(_ command: Command, _ symbol: String) -> some View {
        Button {
            model.controller?.perform(command)
        } label: {
            Image(systemName: symbol).frame(width: 16, height: 20)
        }
        .accessibilityLabel(command.title).help(command.title).buttonStyle(.borderless)
        .disabled(model.controller?.enabled(command) != true)
    }

    private func row(_ i: Int, _ page: Page, _ source: DocumentSource) -> some View {
        let selected = model.selection.indices.contains(i)
        return VStack(spacing: 7) {
            ThumbnailView(page: page, source: source, cache: model.thumbnails)
                .overlay(alignment: .topTrailing) {
                    if page.layer.style.bookmarked {
                        Image(systemName: "bookmark.fill").foregroundStyle(.orange).shadow(radius: 1).padding(4)
                    }
                }
            Text("\(i + 1)")
                .font(.system(size: 11, weight: .medium)).monospacedDigit()
                .foregroundStyle(selected ? Color.white : Color.secondary)
                .padding(.horizontal, 7).padding(.vertical, 1)
                .background(selected ? Color.accentColor : .clear, in: Capsule())
        }.padding(.vertical, 10).frame(maxWidth: .infinity)
            .background(
                selected ? Color.accentColor.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 10)
            )
            .contentShape(Rectangle())
            .onTapGesture { model.selectPage(i) }
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { model.selectPage(i) }
            .help("\(source.name) · 第 \(page.offset + 1) 页")
            .accessibilityLabel("第 \(i + 1) 页，\(source.name)")
            .accessibilityAddTraits(selected ? .isSelected : [])
            .contextMenu { PageMenu(model: model, index: i) }
    }
}

struct PageMenu: View {
    @ObservedObject var model: Workspace
    let index: Int
    var body: some View {
        let count = model.selection.indices.contains(index) ? model.selection.indices.count : 1
        Group {
            if count > 1 { Text("已选 \(count) 页") }
            Button("向左旋转") { model.contextAction(.left, at: index) }
            Button("向右旋转") { model.contextAction(.right, at: index) }
            Divider()
            Button("创建页面副本") { model.contextAction(.duplicate, at: index) }
            Button(count > 1 ? "导出选中页面…" : "导出这一页…") { model.contextAction(.pageExport, at: index) }
            Button("插入空白页") { model.contextAction(.blank, at: index) }
            Divider()
            Button("删除页面", role: .destructive) { model.contextAction(.remove, at: index) }
                .disabled(count == model.pages.count)
        }.disabled(!model.canEdit)
    }
}

private struct ThumbnailFrames: PreferenceKey {
    static let defaultValue: [UInt64: CGRect] = [:]
    static func reduce(value: inout [UInt64: CGRect], nextValue: () -> [UInt64: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

struct PageDrag {
    let source: UInt64
    var location: CGPoint

    func target(in frames: [UInt64: CGRect], size: CGSize) -> UInt64? {
        let viewport = CGRect(origin: .zero, size: size)
        guard viewport.contains(location) else { return nil }
        let visible = frames.filter { $0.value.intersects(viewport) }
        if let match = visible.first(where: { $0.value.minY <= location.y && location.y < $0.value.maxY }) {
            return match.key
        }
        return visible.min { abs($0.value.midY - location.y) < abs($1.value.midY - location.y) }?.key
    }

    func scrollStep(in size: CGSize) -> Int {
        guard CGRect(origin: .zero, size: size).contains(location) else { return 0 }
        if location.y < 24 { return -1 }
        if location.y > size.height - 24 { return 1 }
        return 0
    }
}

struct ThumbnailView: View {
    let page: Page
    let source: DocumentSource
    let cache: Thumbnails
    @State private var image: CGImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 2).resizable().interpolation(.high).scaledToFit()
                    .frame(maxWidth: 130, maxHeight: 148)
                    .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
            } else {
                Image(systemName: failed ? "exclamationmark.triangle" : "doc")
                    .foregroundStyle(.secondary).frame(width: 96, height: 96)
            }
        }.task(id: page) {
            failed = false
            do {
                let result = try await cache.image(page, from: source)
                if !Task.isCancelled { image = result }
            } catch {
                if !Task.isCancelled {
                    image = nil
                    failed = true
                }
            }
        }
    }
}
