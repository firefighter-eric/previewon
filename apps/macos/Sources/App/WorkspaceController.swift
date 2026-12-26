import AppKit
import PDFKit
import SwiftUI

@MainActor
final class WorkspaceController: NSWindowController, NSWindowDelegate, NSMenuItemValidation {
    let model: Workspace
    var didClose: (() -> Void)?
    private var toolbarOwner: DocumentToolbar?
    private var delegate: AppDelegate? { NSApp.delegate as? AppDelegate }

    init() {
        model = Workspace()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 710, height: 480),
            styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        super.init(window: window)
        model.controller = self
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.title = "PreviewOn"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.tabbingMode = .disallowed
        window.contentViewController = NSHostingController(rootView: WorkspaceView(model: model))
        window.setContentSize(NSSize(width: 710, height: 480))
        window.center()
    }

    required init?(coder: NSCoder) { nil }

    func presentDocument() {
        guard let window else { return }
        window.styleMask.insert(.resizable)
        window.titlebarAppearsTransparent = false
        window.titleVisibility = .visible
        window.isMovableByWindowBackground = false
        window.toolbarStyle = .unified
        let toolbar = DocumentToolbar(controller: self)
        toolbarOwner = toolbar
        window.toolbar = toolbar.toolbar
        window.contentMinSize = NSSize(width: 660, height: 430)
        let visible = window.screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        if !window.setFrameUsingName("PreviewOnDocument") {
            let width = min(1160, visible.width * 0.90)
            let height = min(850, visible.height * 0.90)
            window.setFrame(
                NSRect(
                    x: visible.midX - width / 2, y: visible.midY - height / 2,
                    width: width, height: height), display: true)
        }
        updateWindow()
        Task { @MainActor [weak self] in
            guard let self else { return }
            window.makeFirstResponder(model.reader)
            model.zoom()
        }
    }

    func updateWindow() {
        guard let window else { return }
        window.title = model.title
        window.isDocumentEdited = model.isDirty
        if let book = model.book {
            window.subtitle =
                book.plan.snapshot.readOnly ? "只读" : "第 \(model.index + 1) 页，共 \(model.pages.count) 页"
        }
        if model.selection.indices.count > 1 {
            window.subtitle = "已选 \(model.selection.indices.count) 页，共 \(model.pages.count) 页"
        }
        window.toolbar?.validateVisibleItems()
    }

    func confirmClose() -> Bool {
        if model.isBusy {
            model.notify("请等待当前操作结束")
            return false
        }
        guard model.isDirty else { return true }
        let alert = NSAlert()
        alert.messageText = "关闭“\(model.title)”并放弃未导出的修改？"
        alert.informativeText = "原始文件保持不变。要保留这次修改，请先导出 PDF 副本。"
        alert.addButton(withTitle: "继续编辑")
        let discard = alert.addButton(withTitle: "放弃修改")
        discard.hasDestructiveAction = true
        alert.addButton(withTitle: "导出副本…")
        let answer = alert.runModal()
        if answer == .alertThirdButtonReturn { save(.pdf) }
        return answer == .alertSecondButtonReturn
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { confirmClose() }

    func windowWillClose(_ notification: Notification) {
        if model.book != nil { window?.saveFrame(usingName: "PreviewOnDocument") }
        model.shutDown()
        didClose?()
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        if model.cropMode { model.cropRect = nil }
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard let command = Command(rawValue: menuItem.tag) else { return false }
        if command == .continuous { menuItem.state = model.continuous ? .on : .off }
        if command == .facing { menuItem.state = model.facing ? .on : .off }
        if command == .overview { menuItem.state = model.overview ? .on : .off }
        let count = model.selection.indices.count
        switch command {
        case .markup: menuItem.title = model.markup.visible ? "隐藏标记工具栏" : command.title
        case .bookmark: menuItem.title = model.current?.layer.style.bookmarked == true ? "移除书签" : command.title
        case .pageExport: menuItem.title = count > 1 ? "导出选中的 \(count) 页为 PDF…" : command.title
        case .remove:
            menuItem.title =
                model.selectedMark != nil
                ? Command.removeMark.title : count > 1 ? "删除选中的 \(count) 页" : command.title
        case .duplicate: menuItem.title = count > 1 ? "复制选中的 \(count) 页" : command.title
        default: break
        }
        return enabled(command)
    }

    func enabled(_ command: Command) -> Bool {
        guard let book = model.book, !model.isBusy else { return false }
        if let editor = window?.firstResponder as? NSTextView, editor.isEditable {
            switch command {
            case .undo: return editor.undoManager?.canUndo == true
            case .redo: return editor.undoManager?.canRedo == true
            case .remove: return false
            default: break
            }
        }
        let state = book.plan.snapshot
        if model.cropMode { return command == .crop }
        switch command {
        case .undo: return state.canUndo
        case .redo: return state.canRedo
        case .adjustColor, .flipHorizontal, .flipVertical, .removeBackground:
            return model.canEdit && model.source?.isImage == true
        case .removeMark: return model.canEdit && model.selectedMark != nil
        case .remove:
            return model.canEdit
                && (model.selectedMark != nil
                    || (!model.markup.visible && state.pages.count > model.selection.indices.count))
        case .earlier: return model.canEdit && (model.selection.indices.first ?? 0) > 0
        case .later: return model.canEdit && (model.selection.indices.last ?? model.index) + 1 < state.pages.count
        case .first: return model.index > 0
        case .last: return model.index + 1 < state.pages.count
        case .previous: return model.previousPage >= 0
        case .next: return model.nextPage < state.pages.count
        case .back, .forward:
            guard let id = model.current?.id else { return false }
            return model.history.destination(forward: command == .forward, current: id, in: model.pages) != nil
        case .zoomSelection, .findSelection: return !(model.reader.currentSelection?.string?.isEmpty ?? true)
        case .findNext, .findPrevious: return model.search.current != nil
        case .clearHighlights: return model.canEdit && model.newHighlights
        case .resetCrop: return model.canEdit && model.current?.crop != .init(x: 0, y: 0, width: 1, height: 1)
        case .markup, .bookmark, .underline, .strikeOut, .blank, .review, .text, .export, .png, .jpeg, .bmp, .tiff,
            .heic, .pageExport, .left, .right, .duplicate, .insert, .crop,
            .highlight:
            return model.canEdit
        case .print: return book.pdf.allowsPrinting
        default: return true
        }
    }

    @objc func performCommand(_ sender: Any) {
        let tag = (sender as? NSMenuItem)?.tag ?? (sender as? NSToolbarItem)?.tag ?? 0
        if let command = Command(rawValue: tag) { perform(command) }
    }

    func perform(_ command: Command) {
        guard enabled(command) else { return }
        if let editor = window?.firstResponder as? NSTextView, editor.isEditable {
            if command == .undo {
                editor.undoManager?.undo()
                return
            }
            if command == .redo {
                editor.undoManager?.redo()
                return
            }
        }
        switch command {
        case .sidebar:
            model.overview = false
            model.sidebar.toggle()
        case .selectPages: model.selectAllPages()
        case .blank: model.insertBlankPage()
        case .insert: delegate?.chooseFiles(in: self, insert: true)
        case .review: model.inspectExport()
        case .export: save(.pdf)
        case .pageExport:
            let indices = model.selection.indices
            save(indices.count > 1 ? .selectedPDF(Array(indices)) : .pagePDF(model.index))
        case .png, .jpeg, .heic, .tiff, .bmp:
            if let type = command.imageFormat { save(.image(model.index, type)) }
        case .undo: model.apply(.undo)
        case .redo: model.apply(.redo)
        case .left: model.actOnSelection(.left)
        case .right: model.actOnSelection(.right)
        case .duplicate: model.actOnSelection(.duplicate)
        case .remove: model.selectedMark != nil ? model.removeMark() : model.actOnSelection(.remove)
        case .earlier: model.actOnSelection(.move(to: (model.selection.indices.first ?? model.index) - 1))
        case .later: model.actOnSelection(.move(to: (model.selection.indices.first ?? model.index) + 1))
        case .zoomIn: model.zoom(model.reader.scaleFactor * 1.25)
        case .zoomOut: model.zoom(model.reader.scaleFactor / 1.25)
        case .actual: model.zoom(1)
        case .fit: model.zoom()
        case .fitWidth: model.fitWidth()
        case .continuous: model.setLayout(facing: model.facing, continuous: !model.continuous)
        case .facing: model.setLayout(facing: !model.facing, continuous: model.continuous)
        case .first: model.go(0)
        case .last: model.go(model.pages.count - 1)
        case .back, .forward: model.travel(forward: command == .forward)
        case .zoomSelection: model.zoomToText()
        case .zoomCustom: model.zoomEntryVisible = true
        case .overview: model.toggleOverview()
        case .outline: model.revealSidebar(.outline)
        case .annotations: model.revealSidebar(.annotations)
        case .findSelection:
            model.search.query = model.reader.currentSelection?.string ?? ""
            model.beginSearch()
        case .previous: model.go(model.previousPage)
        case .next: model.go(model.nextPage)
        case .search: model.beginSearch()
        case .findNext, .findPrevious:
            model.search.advance(command == .findNext ? 1 : -1)
            model.revealSearchResult()
        case .crop: model.cropMode ? model.cancelCrop() : model.beginCrop()
        case .resetCrop: model.apply(.crop(.init(x: 0, y: 0, width: 1, height: 1)))
        case .adjustColor: model.showImageAdjustment()
        case .removeBackground: model.showImageAdjustment(background: true)
        case .flipHorizontal: model.flipImage(horizontal: true)
        case .flipVertical: model.flipImage(horizontal: false)
        case .markup: model.toggleMarkup()
        case .removeMark: model.removeMark()
        case .bookmark: model.toggleBookmark()
        case .bookmarks: model.revealSidebar(.bookmarks)
        case .underline: model.markText(.underline)
        case .strikeOut: model.markText(.strikeOut)
        case .highlight: model.highlight()
        case .clearHighlights: model.clearAddedHighlights()
        case .text: model.show(.text)
        case .info: model.show(.info)
        case .goToPage: model.pageEntryVisible = true
        case .print:
            if let window,
                let job = model.book?.pdf.printOperation(
                    for: .shared, scalingMode: .pageScaleToFit,
                    autoRotate: true)
            {
                job.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
            }
        case .tools: break
        }
        window?.toolbar?.validateVisibleItems()
    }

    private func save(_ output: Output) {
        guard let window, window.attachedSheet == nil else { return }
        let panel = NSSavePanel()
        let name = (model.title as NSString).deletingPathExtension
        let suffix =
            switch output {
            case .pdf: "副本"
            case .selectedPDF(let indices): "选中\(indices.count)页"
            default: "第\(model.index + 1)页"
            }
        panel.identifier = NSUserInterfaceItemIdentifier("PreviewOn.Export.\(output.type.identifier)")
        panel.allowedContentTypes = [output.type]
        if #available(macOS 15.0, *) { panel.currentContentType = output.type }
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = "\(name) - \(suffix).\(output.type.preferredFilenameExtension ?? "pdf")"
        panel.title = "导出副本"
        panel.prompt = "导出"
        panel.showsTagField = false
        panel.canCreateDirectories = true
        panel.message =
            output.type == .pdf
            ? "原件不会被修改。PDF 的裁剪区域可以恢复，请勿用裁剪遮盖敏感信息。"
            : "仅导出当前页的可见范围。原件不会被修改。"
        var controls: ImageExportControls?
        if case .image(_, let format, _) = output, let page = model.book?.pdf.page(at: model.index) {
            do {
                let dpi = model.current.flatMap { item in model.source?.imageInfo.dropFirst(item.offset).first?.dpi
                }
                let settings = try ImageExportControls(
                    page: page, isImage: model.source?.isImage == true, format: format, dpi: dpi)
                controls = settings
                let accessory = NSHostingView(rootView: ImageExportView(controls: settings))
                accessory.setFrameSize(accessory.fittingSize)
                panel.accessoryView = accessory
                panel.delegate = settings
            } catch {
                model.error = message(for: error)
                return
            }
        }
        panel.beginSheetModal(for: window) { [weak self, controls] result in
            guard let self, result == .OK, let url = panel.url else { return }
            do {
                let configured = try controls?.configured(output) ?? output
                model.export(configured, destination: url)
            } catch {
                model.error = message(for: error)
            }
        }
    }
}
