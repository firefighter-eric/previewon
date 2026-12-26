import AppKit
import Combine
import PDFKit
import PreviewOnKernel

@MainActor
final class Workspace: NSObject, ObservableObject {
    enum Inspector { case text, info, review }

    @Published private(set) var book: Book?
    @Published private(set) var revision: UInt64 = 0
    @Published private(set) var index = 0
    @Published private(set) var busy: String?
    @Published var sidebar = true
    @Published var sidebarMode = SidebarMode.thumbnails
    @Published var overview = false
    @Published var selection = PageSelection()
    private var selectionHistory = [UInt64: PageSelection]()
    @Published var inspector: Inspector?
    @Published var continuous = false
    @Published var facing = false
    @Published var imageDraft: ImageDraft?
    @Published var zoomEntryVisible = false
    @Published var focusRequest = 0
    private var previousSidebar: SidebarMode?
    var history = ReadingHistory()
    @Published var cropMode = false
    @Published var cropRect: CGRect?
    @Published var scale = 1.0
    @Published var error: String?
    @Published var notice: String?
    @Published private(set) var review: ExportReview?
    @Published var recognition: RecognizedText?
    @Published private(set) var locatedLine: Int?
    @Published var recognizing = false
    @Published var recognitionError: String?
    @Published var searchVisible = false
    @Published var search = SearchState()
    @Published var pageEntryVisible = false
    @Published var markup = MarkupState()
    @Published var textDraft: TextDraft?

    // PDFKit computes a fitting scale before SwiftUI attaches the view.
    let reader = ReaderView(frame: NSRect(x: 0, y: 0, width: 640, height: 480))
    let thumbnails = Thumbnails()
    weak var controller: WorkspaceController?
    private var work: Task<Void, Never>?
    private var recognitionTask: Task<Void, Never>?
    private var noticeTask: Task<Void, Never>?
    private var updatingReader = false
    private var requestedFit = true

    var isBusy: Bool { busy != nil }
    var pages: [Page] { book?.plan.pages ?? [] }
    var current: Page? { pages.indices.contains(index) ? pages[index] : nil }
    var source: DocumentSource? { current.flatMap { book?.plan.sources[$0.source] } }
    var canEdit: Bool { book?.plan.snapshot.readOnly == false && !isBusy }
    var isDirty: Bool { book?.plan.snapshot.dirty ?? false }
    var title: String {
        guard let book else { return "PreviewOn" }
        return book.baseName
    }

    override init() {
        super.init()
        reader.workspace = self
        reader.pageOverlayViewProvider = reader
        reader.acceptsDraggedFiles = false
        reader.displayMode = .singlePage
        reader.displayBox = .cropBox
        reader.displaysPageBreaks = true
        reader.autoScales = true
        reader.displaysAsBook = false
        let center = NotificationCenter.default
        center.addObserver(
            self, selector: #selector(visiblePageChanged), name: .PDFViewPageChanged, object: reader)
        center.addObserver(self, selector: #selector(scaleChanged), name: .PDFViewScaleChanged, object: reader)
    }

    func shutDown() {
        work?.cancel()
        recognitionTask?.cancel()
        noticeTask?.cancel()
        search.cancel()
        NotificationCenter.default.removeObserver(self)
        reader.document = nil
    }

    func load(_ urls: [URL], insert: Bool = false, example: Bool = false) {
        guard !isBusy, insert ? canEdit : book == nil else { return }
        let firstID = (book?.lastID ?? 0) + 1
        let budget = book?.remainingBytes ?? DocumentSource.byteLimit
        let position = (selection.indices.last ?? index) + 1
        let wasSingle = pages.count == 1
        run(
            "正在打开文件…",
            operation: {
                try DocumentSource.load(urls, startingAt: firstID, budget: budget)
            },
            completion: { model, sources in
                if insert, let book = model.book {
                    let focus = try book.insert(sources, at: position)
                    if wasSingle { model.sidebar = true }
                    model.syncReader(focus: focus)
                } else {
                    let book = try Book(sources: sources)
                    model.book = book
                    model.sidebar = book.plan.pages.count > 1
                    model.controller?.presentDocument()
                    model.syncReader(focus: 0)
                }
                if !example {
                    for url in urls { NSDocumentController.shared.noteNewRecentDocumentURL(url) }
                }
            })
    }

    func accept(_ urls: [URL]) -> Bool {
        let files = urls.filter(\.isFileURL)
        guard !files.isEmpty && !isBusy else { return false }
        if book == nil || canEdit {
            load(files, insert: book != nil)
        } else {
            (NSApp.delegate as? AppDelegate)?.open(files)
        }
        return true
    }

    func openExample() {
        guard let url = Bundle.main.url(forResource: "北境手记", withExtension: "pdf") else {
            error = "示例文档未包含在应用中，请使用项目构建脚本。"
            return
        }
        (NSApp.delegate as? AppDelegate)?.open([url], in: controller, example: true)
    }

    func apply(_ edit: Edit, at target: Int? = nil, selecting: PageSelection? = nil) {
        guard let book, canEdit else { return }
        let wasSingle = pages.count == 1
        do {
            updatingReader = true
            defer { updatingReader = false }
            let old = selection
            let oldPage = current
            let point = reader.currentDestination?.point
            let focus = try book.apply(edit, at: target ?? index)
            if book.plan.snapshot.revision == revision { return }
            selectionHistory[revision] = old
            if selectionHistory.count > 201, let first = selectionHistory.keys.min() {
                selectionHistory[first] = nil
            }
            if wasSingle && pages.count > 1 { sidebar = true }
            let restored = selecting ?? selectionHistory[book.plan.snapshot.revision]
            let newPage = pages[restored?.focus ?? focus]
            let preserve =
                oldPage?.id == newPage.id && oldPage?.crop == newPage.crop && oldPage?.turns == newPage.turns
            syncReader(focus: focus, selecting: restored, location: preserve ? point : nil)
        } catch { self.error = message(for: error) }
    }

    func syncReader(focus fallback: Int, selecting: PageSelection? = nil, location: CGPoint? = nil) {
        guard let book else { return }
        updatingReader = true
        cancelCrop()
        search.cancel()
        notice = nil
        markup.selected = nil
        revision = book.plan.snapshot.revision
        selection = selecting ?? PageSelection(fallback)
        let focus = selection.focus
        index = focus
        review = nil
        let oldScale = reader.scaleFactor
        reader.document = nil
        reader.document = book.pdf
        reader.minScaleFactor = 0.02
        reader.maxScaleFactor = 20
        reader.autoScales = requestedFit
        if !requestedFit { reader.scaleFactor = oldScale }
        if let page = book.pdf.page(at: focus) {
            if let location, !requestedFit, location.x.isFinite, location.y.isFinite {
                reader.go(to: PDFDestination(page: page, at: location))
            } else {
                reader.go(to: page)
            }
        }
        updatingReader = false
        updateInspector()
        if searchVisible { search.start(in: book.plan) }
        controller?.updateWindow()
    }

    func go(_ target: Int, selecting: PageSelection? = nil, remember: Bool = true) {
        guard let book, book.plan.pages.indices.contains(target),
            let page = book.pdf.page(at: target)
        else { return }
        if remember, target != index, let id = current?.id { history.record(id) }
        cancelCrop()
        updatingReader = true
        reader.go(to: page)
        updatingReader = false
        selection = selecting ?? PageSelection(target)
        setIndex(target)
        controller?.updateWindow()
    }

    func focusVisiblePage(_ target: Int) {
        guard pages.indices.contains(target) else { return }
        selection = PageSelection(target)
        setIndex(target)
    }

    private func setIndex(_ target: Int) {
        guard target != index, pages.indices.contains(target) else { return }
        index = target
        markup.selected = nil
        updateInspector()
        controller?.updateWindow()
    }

    @objc private func visiblePageChanged() {
        guard !updatingReader, let book, let page = reader.currentPage else { return }
        let target = book.pdf.index(for: page)
        guard target != index, pages.indices.contains(target) else { return }
        if facing, index / 2 == target / 2 { return }
        selection = PageSelection(target)
        setIndex(target)
    }

    @objc private func scaleChanged() {
        guard reader.scaleFactor.isFinite && reader.scaleFactor > 0 else { return }
        scale = reader.scaleFactor
    }

    func zoom(_ value: CGFloat? = nil) {
        requestedFit = value == nil
        reader.autoScales = requestedFit
        if let value { reader.scaleFactor = min(20, max(0.02, value)) }
    }

    func fitWidth() {
        guard let page = book?.pdf.page(at: index) else { return }
        let box = page.bounds(for: .cropBox)
        var width = page.rotation % 180 == 0 ? box.width : box.height
        if facing, let other = book?.pdf.page(at: index ^ 1) {
            let adjacent = other.bounds(for: .cropBox)
            width += (other.rotation % 180 == 0 ? adjacent.width : adjacent.height) + 6
        }
        guard width > 0 else { return }
        zoom((reader.bounds.width - 28) / width)
    }

    func setLayout(facing: Bool, continuous: Bool) {
        self.facing = facing
        self.continuous = continuous
        overview = false
        let target = index
        updatingReader = true
        reader.displayMode =
            facing
            ? (continuous ? .twoUpContinuous : .twoUp)
            : (continuous ? .singlePageContinuous : .singlePage)
        updatingReader = false
        go(target, selecting: selection, remember: false)
        if requestedFit { zoom() }
    }

    func notify(_ msg: String) {
        noticeTask?.cancel()
        notice = msg
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { self?.notice = nil }
        }
    }

    func inspectExport() {
        guard let book, canEdit else { return }
        if inspector != .review { show(.review) }
        guard review == nil else { return }
        let plan = book.plan
        run(
            "正在检查 PDF 副本…",
            operation: { try ExportReview.prepare(plan) },
            completion: { model, result in model.review = result })
    }

    func export(_ output: Output, destination: URL) {
        guard let book, canEdit else { return }
        let plan = book.plan
        let openFiles = (NSApp.delegate as? AppDelegate)?.sourceURLs ?? []
        let paths = Array(Set(openFiles + book.originals))
        let review = self.review
        run(
            "正在导出副本…",
            operation: {
                try Exporter.write(plan, output: output, to: destination, originals: paths, review: review)
            },
            completion: { model, size in
                if case .pdf = output {
                    try model.book?.saved(plan.snapshot.revision)
                    model.objectWillChange.send()
                    model.controller?.updateWindow()
                }
                let bytes = ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
                model.notify("已导出 \(destination.lastPathComponent) · \(bytes)")
            })
    }

    func adjust(_ style: PageStyle) {
        guard let record = current, let source, source.isImage, canEdit, record.layer.style != style else {
            return
        }
        guard style.hasImageEffects else {
            apply(.style(style))
            return
        }
        run(
            "正在处理图片…",
            operation: {
                guard let doc = PDFDocument(data: source.data), let original = doc.page(at: record.offset) else {
                    throw DocumentError.invalidPage
                }
                return try source.variants.data(page: original, offset: record.offset, style: style)
            },
            completion: { model, bytes in
                guard record.id == model.current?.id, !bytes.isEmpty else { throw DocumentError.invalidPage }
                model.busy = nil
                model.apply(.style(style))
            })
    }

    func flipImage(horizontal: Bool) {
        guard let record = current else { return }
        var style = record.layer.style
        style.flip(horizontal: horizontal, turns: record.turns)
        adjust(style)
    }

    func showImageAdjustment(background: Bool = false) {
        guard canEdit, let record = current, let source, source.isImage else { return }
        imageDraft = ImageDraft(page: record, source: source, background: background)
    }

    private func run<T: Sendable>(
        _ title: String, operation: @escaping @Sendable () throws -> T,
        completion: @escaping @MainActor (Workspace, T) throws -> Void
    ) {
        guard !isBusy else { return }
        busy = title
        work = Task { [weak self] in
            let job = Task.detached(priority: .userInitiated, operation: operation)
            do {
                let result = try await withTaskCancellationHandler {
                    try await job.value
                } onCancel: {
                    job.cancel()
                }
                guard let self, !Task.isCancelled else { return }
                try completion(self, result)
            } catch {
                if !Task.isCancelled { self?.error = message(for: error) }
            }
            self?.busy = nil
            self?.controller?.updateWindow()
        }
    }
}

extension Workspace {
    func updateInspector(forceOCR: Bool = false) {
        recognitionTask?.cancel()
        clearLocatedLine()
        recognition = nil
        recognitionError = nil
        recognizing = false
        guard inspector == .text, let plan = book?.plan, !plan.snapshot.readOnly else { return }
        let page = index
        recognizing = true
        recognitionTask = Task { [weak self] in
            // Avoid starting expensive recognition for pages passed during
            // a fast scroll. Late results never replace the next page.
            if !forceOCR {
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled else { return }
            }
            let job = Task.detached(priority: .userInitiated) {
                try TextRecognition.read(plan, index: page, forceOCR: forceOCR)
            }
            do {
                let text = try await withTaskCancellationHandler {
                    try await job.value
                } onCancel: {
                    job.cancel()
                }
                guard !Task.isCancelled else { return }
                self?.recognition = text
            } catch {
                guard !Task.isCancelled else { return }
                self?.recognitionError = message(for: error)
            }
            self?.recognizing = false
        }
    }

    private func clearLocatedLine() {
        reader.clearLocation()
        locatedLine = nil
    }

    func locateLine(_ line: Int) {
        guard !cropMode, let result = recognition, result.lines.indices.contains(line),
            let page = book?.pdf.page(at: index)
        else { return }
        if locatedLine == line {
            clearLocatedLine()
            return
        }
        reader.clearSelection()
        locatedLine = line
        reader.locate(result.lines[line].bounds, on: page)
    }

    func highlightLocatedLine() {
        guard canEdit, !cropMode, let line = locatedLine, let result = recognition,
            result.lines.indices.contains(line), let record = current,
            let page = book?.pdf.page(at: index)
        else { return }
        let normalized = result.lines[line].bounds.normalized(in: page.bounds(for: .cropBox))
        let mark = Markup(kind: .highlight, bounds: normalized.expanded(in: record.crop), color: markup.highlight)
        apply(.marks(first: record.layer.marks.count, remove: 0, insert: [mark]))
    }

    func show(_ panel: Inspector?) {
        inspector = inspector == panel ? nil : panel
        updateInspector()
    }

    func highlight() { markText(.highlight) }

    func beginCrop() {
        guard canEdit else { return }
        if markup.visible { toggleMarkup() }
        clearLocatedLine()
        if searchVisible { closeSearch() }
        if continuous || facing { setLayout(facing: false, continuous: false) }
        overview = false
        zoom()
        reader.clearSelection()
        cropRect = nil
        cropMode = true
    }

    func cancelCrop() {
        cropMode = false
        cropRect = nil
    }

    /// Convert an overlay selection (top-left view coordinates) to the
    /// canonical unrotated page. Rust handles all rotations and nested crops.
    func finishCrop() {
        guard let page = book?.pdf.page(at: index), let record = current, let rect = cropRect,
            rect.width >= 8, rect.height >= 8
        else {
            notify("请在页面中拖出裁剪区域")
            return
        }
        let frame = reader.pageFrame(page)
        let relative = rect.intersection(frame).normalized(in: frame)
        let bottomLeft = CGRect(
            x: relative.minX, y: 1 - relative.maxY,
            width: relative.width, height: relative.height)
        do {
            let result = try Kernel.mapSelection(bottomLeft, within: record.crop, turns: page.rotation / 90)
            apply(.crop(result))
        } catch { self.error = message(for: error) }
    }

    func beginSearch() {
        cancelCrop()
        clearLocatedLine()
        if !searchVisible {
            previousSidebar = sidebar ? sidebarMode : nil
        }
        overview = false
        searchVisible = true
        sidebar = true
        sidebarMode = .results
        focusRequest += 1
        if let plan = book?.plan { search.start(in: plan) }
    }

    func closeSearch() {
        if sidebarMode == .results {
            sidebar = previousSidebar != nil
            sidebarMode = previousSidebar ?? .thumbnails
        }
        searchVisible = false
        search.cancel()
        reader.clearSelection()
        controller?.window?.makeFirstResponder(reader)
    }

    func revealSearchResult() {
        guard let hit = search.current, let page = book?.pdf.page(at: hit.page),
            NSMaxRange(hit.range) <= page.numberOfCharacters,
            let selection = page.selection(for: hit.range)
        else { return }
        if index != hit.page { go(hit.page) }
        reader.setCurrentSelection(selection, animate: false)
        reader.scrollSelectionToVisible(nil)
    }
}
