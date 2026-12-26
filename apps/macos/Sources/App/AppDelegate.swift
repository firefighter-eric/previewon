import AppKit
import UniformTypeIdentifiers

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    private var windows: [WorkspaceController] = []

    var sourceURLs: [URL] {
        windows.flatMap { $0.model.book?.originals ?? [] }
    }

    public static func run() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        app.mainMenu = AppMenus.build(delegate: delegate)
        withExtendedLifetime(delegate) { app.run() }
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        if windows.isEmpty { newWindow(nil) }
        NSApp.activate()
    }

    public func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { false }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { newWindow(nil) }
        return true
    }

    public func application(_ application: NSApplication, open urls: [URL]) {
        open(urls)
    }

    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        for controller in windows where !controller.confirmClose() { return .terminateCancel }
        return .terminateNow
    }

    @objc func newWindow(_ sender: Any?) { _ = makeWindow() }

    private func makeWindow() -> WorkspaceController {
        let controller = WorkspaceController()
        controller.didClose = { [weak self, weak controller] in
            self?.windows.removeAll { $0 === controller }
        }
        windows.append(controller)
        controller.showWindow(nil)
        return controller
    }

    private var availableWindow: WorkspaceController? {
        windows.last { $0.model.book == nil && !$0.model.isBusy }
    }

    func open(_ urls: [URL], in preferred: WorkspaceController? = nil, example: Bool = false) {
        guard !urls.isEmpty else { return }
        let vacant = preferred.flatMap { $0.model.book == nil && !$0.model.isBusy ? $0 : nil }
        let controller = vacant ?? availableWindow ?? makeWindow()
        controller.showWindow(nil)
        controller.model.load(urls, example: example)
    }

    @objc func openFiles(_ sender: Any?) {
        chooseFiles(in: NSApp.mainWindow?.windowController as? WorkspaceController, insert: false)
    }

    func chooseFiles(in controller: WorkspaceController?, insert: Bool) {
        guard controller?.window?.attachedSheet == nil else { return }
        let panel = NSOpenPanel()
        panel.identifier = NSUserInterfaceItemIdentifier("PreviewOn.OpenDocument")
        panel.title = insert ? "在当前页之后插入" : "打开 PDF 或图片"
        panel.prompt = insert ? "插入" : "打开"
        panel.message = "可多选文件，按页面顺序组合为一份文档。"
        panel.allowedContentTypes = DocumentSource.types
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        let complete: (NSApplication.ModalResponse) -> Void = { [weak self, weak controller] response in
            guard response == .OK else { return }
            if insert {
                controller?.model.load(panel.urls, insert: true)
            } else {
                self?.open(panel.urls, in: controller)
            }
        }
        if let window = controller?.window {
            panel.beginSheetModal(for: window, completionHandler: complete)
        } else {
            panel.begin(completionHandler: complete)
        }
    }
}
