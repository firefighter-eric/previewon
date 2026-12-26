import PreviewOnKernel
import SwiftUI

struct MarkupBar: View {
    @ObservedObject var model: Workspace
    @State private var showColors = false
    @State private var showWidths = false
    private let palette: [(String, UInt32)] = [
        ("红色", 0xe03c35), ("橙色", 0xf59117), ("黄色", 0xffd42a), ("绿色", 0x14a96c),
        ("蓝色", 0x1676dc), ("紫色", 0x9251d6), ("粉色", 0xec5492), ("黑色", 0x17181d), ("白色", 0xffffff),
    ]

    private var state: MarkupState { model.markup }
    private var currentKind: MarkKind? { model.selectedMark?.kind ?? state.activeKind }
    private var chosenColor: UInt32 { currentKind == .highlight ? state.highlight : state.stroke }

    var body: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal) {
                HStack(spacing: 5) {
                    tool("选择文本", "text.cursor", .pointer)
                    tool("移动或调整新增标记", "cursorarrow", .select)
                    separator
                    textTools
                    tool(.ink)
                    shapes
                    tool(.arrow)
                    tool(.text)
                    tool(.note)
                    tool(.signature)
                    separator
                    colorMenu
                    if currentKind == .text {
                        Menu {
                            ForEach([10, 12, 14, 16, 18, 20, 24, 28, 32, 36, 48, 64, 96], id: \.self) { n in
                                Button("\(n) 磅") { model.updateMarkStyle(size: Double(n)) }
                            }
                        } label: {
                            Text("\(Int(state.size)) 磅").monospacedDigit()
                        }.fixedSize().help("字号")
                    } else if currentKind?.targetsText != true && currentKind != .note {
                        widthMenu
                    }
                    if let kind = state.activeKind, kind != .ink && kind != .signature {
                        Button {
                            model.insertCentered(kind)
                        } label: {
                            Image(systemName: "plus.rectangle.on.rectangle").frame(width: 27, height: 26)
                        }
                        .accessibilityLabel("置于页面中央").help("置于页面中央  ↩")
                    }
                    if let mark = model.selectedMark {
                        separator
                        if mark.kind == .text || mark.kind == .note {
                            Button {
                                model.editText(mark, replacing: state.selected)
                            } label: {
                                Image(systemName: "pencil")
                            }
                            .help("编辑内容").accessibilityLabel("编辑内容")
                        }
                        Button(role: .destructive) {
                            model.removeMark()
                        } label: {
                            Image(systemName: "trash").frame(width: 26, height: 26)
                        }.help("删除选中标记").accessibilityLabel("删除选中标记")
                    }
                }.fixedSize()
            }.scrollIndicators(.hidden)
            Spacer(minLength: 0)
            Button("完成") { model.toggleMarkup() }.help("关闭标记工具栏  ⇧⌘A")
        }
        .buttonStyle(.borderless).menuStyle(.borderlessButton)
        .frame(height: 43).padding(.horizontal, 12).background(.bar)
    }

    private var separator: some View { Divider().frame(height: 18).padding(.horizontal, 3) }

    private func tool(_ kind: MarkKind) -> some View { tool(kind.title, kind.symbol, .draw(kind)) }
    private func tool(_ title: String, _ icon: String, _ tool: MarkupState.Tool) -> some View {
        Button {
            model.chooseTool(state.tool == tool ? .pointer : tool)
        } label: {
            symbol(icon, active: state.tool == tool)
        }
        .help(title).accessibilityLabel(title).accessibilityAddTraits(state.tool == tool ? .isSelected : [])
    }

    private func symbol(_ name: String, active: Bool) -> some View {
        Image(systemName: name).font(.system(size: 15, weight: .medium))
            .frame(width: 29, height: 28).foregroundStyle(active ? Color.accentColor : .primary)
            .background(active ? Color.accentColor.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
    }

    private var shapes: some View {
        Menu {
            ForEach([MarkKind.rectangle, .ellipse, .line, .arrow, .star, .polygon], id: \.self) { kind in
                Button {
                    model.markup.shape = kind
                    model.chooseTool(.draw(kind))
                } label: {
                    Label(kind.title, systemImage: kind.symbol)
                }
            }
        } label: {
            symbol(state.shape.symbol, active: state.activeKind == state.shape)
        } primaryAction: {
            model.chooseTool(.draw(state.shape))
        }
        .fixedSize().accessibilityLabel("形状").help("插入\(state.shape.title)或选择其他形状")
    }

    private var textTools: some View {
        Menu {
            ForEach([MarkKind.highlight, .underline, .strikeOut], id: \.self) { kind in
                Button {
                    model.markText(kind, allowDrawing: true)
                } label: {
                    Label(kind.title, systemImage: kind.symbol)
                }
            }
            Divider()
            ForEach(Array(palette.prefix(7)), id: \.1) { name, rgb in
                Button {
                    model.markText(.highlight, color: rgb, allowDrawing: true)
                } label: {
                    Label("\(name)高亮", systemImage: "highlighter")
                }
            }
        } label: {
            symbol(state.textStyle.symbol, active: state.activeKind == state.textStyle)
        } primaryAction: {
            model.markText(state.textStyle, allowDrawing: true)
        }
        .fixedSize().help("标记选中文字，或在页面上拖出范围").accessibilityLabel("文本标记")
    }

    private var colorMenu: some View {
        Button {
            showColors.toggle()
        } label: {
            HStack(spacing: 3) {
                swatch(chosenColor)
                Image(systemName: "chevron.down").font(.caption2)
            }.frame(height: 28).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel("标记颜色").help("标记颜色")
            .popover(isPresented: $showColors) {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(28)), count: 3), spacing: 9) {
                    ForEach(palette, id: \.1) { name, rgb in
                        Button {
                            showColors = false
                            model.updateMarkStyle(color: rgb)
                        } label: {
                            swatch(rgb).padding(3)
                                .overlay {
                                    if rgb == chosenColor {
                                        Circle().strokeBorder(Color.accentColor, lineWidth: 1.5)
                                    }
                                }
                        }.buttonStyle(.plain).accessibilityLabel(name).help(name)
                    }
                }.frame(width: 100).padding(14)
            }
    }

    private func swatch(_ rgb: UInt32) -> some View {
        Circle().fill(Color(nsColor: NSColor(rgb: rgb)))
            .overlay { Circle().strokeBorder(.primary.opacity(0.18)) }
            .frame(width: 19, height: 19)
    }

    private var widthMenu: some View {
        Button {
            showWidths.toggle()
        } label: {
            HStack(spacing: 4) {
                Capsule().fill(.primary).frame(width: 22, height: state.weight)
                Image(systemName: "chevron.down").font(.caption2)
            }.frame(height: 28).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel("线宽").help("线宽")
            .popover(isPresented: $showWidths) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach([1.0, 1.5, 2.5, 4, 6, 9, 12], id: \.self) { n in
                        Button {
                            showWidths = false
                            model.updateMarkStyle(weight: n)
                        } label: {
                            HStack {
                                Capsule().frame(width: 46, height: n)
                                Text("\(n.formatted()) 磅").monospacedDigit().font(.callout)
                                Spacer()
                                if n == state.weight {
                                    Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                                }
                            }.frame(width: 128, height: 25).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }.padding(12)
            }
    }
}

struct MarkTextEditor: View {
    @ObservedObject var model: Workspace
    @State var draft: TextDraft
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss
    private var tooLong: Bool { draft.mark.text.utf8.count > 8192 }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(draft.mark.kind.title, systemImage: draft.mark.kind.symbol).font(.headline)
            TextEditor(text: $draft.mark.text).font(.body).focused($focused)
                .padding(6).scrollContentBackground(.hidden).frame(height: 112)
                .background(.background, in: RoundedRectangle(cornerRadius: 8))
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary) }
            if tooLong { Text("文字过长，请缩短后再试。").foregroundStyle(.red) }
            if draft.mark.kind == .text {
                Picker("字号", selection: $draft.mark.size) {
                    ForEach([10.0, 12, 14, 16, 18, 20, 24, 28, 32, 36, 48, 64, 96], id: \.self) { value in
                        Text("\(Int(value)) 磅").tag(value)
                    }
                }.fixedSize()
            }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(draft.index == nil ? "添加" : "完成") { model.saveText(draft) }
                    .keyboardShortcut(.return, modifiers: .command)
                    .buttonStyle(.borderedProminent)
                    .disabled(tooLong || draft.mark.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.frame(width: 354).padding(22)
            .onAppear { focused = true }
    }
}
