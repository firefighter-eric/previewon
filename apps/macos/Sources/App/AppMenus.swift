import AppKit

enum Command: Int {
    case sidebar = 1
    case insert
    case export
    case pageExport
    case png
    case jpeg
    case undo
    case redo
    case left
    case right
    case duplicate
    case remove, earlier, later, zoomIn, zoomOut, actual, fit, fitWidth, continuous
    case previous, next, search, findNext, findPrevious, crop, resetCrop, highlight, clearHighlights
    case text, info, print, goToPage, tools, review
    case selectPages, blank, facing, overview, outline, annotations, first, last, back, forward, findSelection,
        zoomSelection, zoomCustom

    case markup, bookmark, bookmarks, underline, strikeOut, removeMark

    case heic, tiff, bmp
    case adjustColor, flipHorizontal, flipVertical, removeBackground

    var imageFormat: RasterFormat? {
        switch self {
        case .heic: .heic
        case .tiff: .tiff
        case .bmp: .bmp
        case .png: .png
        case .jpeg: .jpeg
        default: nil
        }
    }

    var title: String {
        switch self {
        case .adjustColor: "调整颜色…"
        case .flipHorizontal: "水平翻转"
        case .flipVertical: "垂直翻转"
        case .removeBackground: "移除背景…"
        case .markup: "显示标记工具栏"
        case .bookmark: "添加书签"
        case .bookmarks: "新增书签"
        case .removeMark: "删除选中标记"
        case .underline: "给所选文字加下划线"
        case .strikeOut: "给所选文字加删除线"
        case .facing: "双页显示"
        case .overview: "页面总览"
        case .outline: "目录"
        case .annotations: "高亮与备注"
        case .first: "第一页"
        case .last: "最后一页"
        case .back: "返回"
        case .forward: "前进"
        case .findSelection: "使用所选内容查找"
        case .zoomSelection: "缩放到所选文字"
        case .zoomCustom: "自定缩放比例…"
        case .selectPages: "选择所有页面"
        case .blank: "插入空白页"
        case .sidebar: "显示或隐藏边栏"
        case .insert: "插入文件…"
        case .export: "导出 PDF 副本…"
        case .pageExport: "导出当前页为 PDF…"
        case .heic: "导出当前页为 HEIC…"
        case .tiff: "导出当前页为 TIFF…"
        case .bmp: "导出当前页为 BMP…"
        case .png: "导出当前页为 PNG…"
        case .jpeg: "导出当前页为 JPEG…"
        case .undo: "撤销"
        case .redo: "重做"
        case .left: "向左旋转"
        case .right: "向右旋转"
        case .duplicate: "创建页面副本"
        case .remove: "删除当前页"
        case .earlier: "页面前移"
        case .later: "页面后移"
        case .zoomIn: "放大"
        case .zoomOut: "缩小"
        case .actual: "实际大小"
        case .fit: "适合窗口"
        case .fitWidth: "适合宽度"
        case .continuous: "连续滚动"
        case .previous: "上一页"
        case .next: "下一页"
        case .search: "查找…"
        case .findNext: "查找下一处"
        case .findPrevious: "查找上一处"
        case .crop: "裁剪页面"
        case .resetCrop: "恢复原始范围"
        case .highlight: "高亮所选文字"
        case .clearHighlights: "清除本页新增高亮"
        case .text: "提取文字"
        case .info: "页面信息"
        case .print: "打印…"
        case .goToPage: "前往页面…"
        case .tools: "更多操作"
        case .review: "导出前检查"
        }
    }
}

@MainActor
enum AppMenus {
    static func build(delegate: AppDelegate) -> NSMenu {
        let root = NSMenu()
        func submenu(_ title: String) -> NSMenu {
            let item = root.addItem(withTitle: title, action: nil, keyEquivalent: "")
            let menu = NSMenu(title: title)
            item.submenu = menu
            return menu
        }
        let app = submenu("PreviewOn")
        app.addItem(
            withTitle: "关于 PreviewOn", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            keyEquivalent: "")
        app.addItem(.separator())
        let services = NSMenu(title: "服务")
        app.addItem(withTitle: "服务", action: nil, keyEquivalent: "").submenu = services
        NSApp.servicesMenu = services
        app.addItem(.separator())
        app.addItem(withTitle: "隐藏 PreviewOn", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(
            withTitle: "隐藏其他", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h"
        )
        .keyEquivalentModifierMask = [.command, .option]
        app.addItem(
            withTitle: "全部显示", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "退出 PreviewOn", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let file = submenu("文件")
        file.addItem(withTitle: "新建窗口", action: #selector(AppDelegate.newWindow(_:)), keyEquivalent: "n").target =
            delegate
        file.addItem(withTitle: "打开…", action: #selector(AppDelegate.openFiles(_:)), keyEquivalent: "o").target =
            delegate
        file.add(.insert, "o", [.command, .shift])
        file.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        file.addItem(.separator())
        file.add(.review, "e", [.command, .shift])
        file.add(.export, "s")
        file.add(.pageExport, "s", [.command, .shift])
        file.addImageOptions()
        file.addItem(.separator())
        file.add(.print, "p")

        let edit = submenu("编辑")
        edit.add(.undo, "z")
        edit.add(.redo, "z", [.command, .shift])
        edit.addItem(.separator())
        edit.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(.separator())
        edit.add(.selectPages, "a", [.command, .option])
        edit.add(.search, "f")
        edit.add(.findSelection, "e")
        edit.add(.findNext, "g")
        edit.add(.findPrevious, "g", [.command, .shift])

        let view = submenu("显示")
        view.add(.sidebar, "1", [.command, .option])
        view.add(.outline, "2", [.command, .option])
        view.add(.annotations, "3", [.command, .option])
        view.add(.bookmarks, "5", [.command, .option])
        view.add(.markup, "a", [.command, .shift])
        view.add(.overview, "4", [.command, .option])
        view.add(.info, "i")
        view.add(.continuous, "2")
        view.add(.facing, "3")
        view.addItem(.separator())
        view.add(.zoomIn, "=")
        view.add(.zoomOut, "-")
        view.add(.actual, "1")
        view.add(.fit, "0")
        view.add(.fitWidth, "9")
        view.add(.zoomSelection)
        view.add(.zoomCustom)

        let go = submenu("前往")
        go.add(.previous, "[")
        go.add(.next, "]")
        go.add(.first, String(UnicodeScalar(NSUpArrowFunctionKey)!), [.command])
        go.add(.last, String(UnicodeScalar(NSDownArrowFunctionKey)!), [.command])
        go.add(.goToPage, "g", [.command, .option])
        go.addItem(.separator())
        go.add(.back, String(UnicodeScalar(NSLeftArrowFunctionKey)!), [.command])
        go.add(.forward, String(UnicodeScalar(NSRightArrowFunctionKey)!), [.command])

        let pages = submenu("页面")
        pages.add(.left, "l")
        pages.add(.right, "r")
        pages.add(.crop, "k")
        pages.add(.resetCrop)
        pages.add(.flipHorizontal)
        pages.add(.flipVertical)
        pages.add(.adjustColor, "c", [.command, .option])
        pages.add(.removeBackground)
        pages.addItem(.separator())
        pages.add(.bookmark, "d")
        pages.add(.highlight, "h", [.command, .shift])
        pages.add(.underline, "u", [.command, .shift])
        pages.add(.strikeOut, "x", [.command, .shift])
        pages.add(.removeMark)
        pages.add(.clearHighlights)
        pages.add(.text, "t", [.command, .shift])
        pages.addItem(.separator())
        pages.add(.blank, "n", [.command, .option])
        pages.add(.earlier, "[", [.command, .option])
        pages.add(.later, "]", [.command, .option])
        pages.add(.duplicate, "d", [.command, .option])
        pages.add(.remove, String(UnicodeScalar(NSBackspaceCharacter)!))

        let window = submenu("窗口")
        window.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: "缩放", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        window.addItem(.separator())
        window.addItem(withTitle: "全部置于前台", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        NSApp.windowsMenu = window
        return root
    }
}

@MainActor
extension NSMenu {
    func addImageOptions() {
        let menu = NSMenu(title: "导出图片")
        addItem(withTitle: "导出图片", action: nil, keyEquivalent: "").submenu = menu
        for command in [Command.png, .jpeg, .heic, .tiff, .bmp] where command.imageFormat?.available == true {
            menu.add(command)
        }
    }

    func add(_ command: Command, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command) {
        let item = addItem(
            withTitle: command.title, action: #selector(WorkspaceController.performCommand(_:)), keyEquivalent: key
        )
        item.tag = command.rawValue
        item.keyEquivalentModifierMask = modifiers
    }
}
