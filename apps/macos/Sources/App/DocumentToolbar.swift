import AppKit

@MainActor
final class DocumentToolbar: NSObject, NSToolbarDelegate {
    let toolbar = NSToolbar(identifier: "PreviewOn.Document")
    private weak var controller: WorkspaceController?
    private let buttons: [(Command, String)] = [
        (.sidebar, "sidebar.left"), (.insert, "doc.badge.plus"),
        (.zoomOut, "minus.magnifyingglass"), (.zoomIn, "plus.magnifyingglass"),
        (.fit, "arrow.up.left.and.arrow.down.right"), (.left, "rotate.left"),
        (.crop, "crop"), (.markup, "pencil.tip.crop.circle"), (.bookmark, "bookmark"), (.highlight, "highlighter"),
        (.text, "text.viewfinder"), (.adjustColor, "slider.horizontal.3"),
        (.removeBackground, "person.crop.rectangle"),
        (.flipHorizontal, "arrow.left.and.right.righttriangle.left.righttriangle.right"),
        (.search, "magnifyingglass"), (.export, "square.and.arrow.up"),
        (.tools, "ellipsis.circle"), (.overview, "square.grid.2x2"), (.back, "chevron.backward"),
        (.forward, "chevron.forward"),
    ]

    init(controller: WorkspaceController) {
        self.controller = controller
        super.init()
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = true
        toolbar.autosavesConfiguration = true
    }

    private func identifier(_ command: Command) -> NSToolbarItem.Identifier {
        .init("PreviewOn.action.\(command.rawValue)")
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [
            identifier(.sidebar), identifier(.insert), .flexibleSpace,
            identifier(.zoomOut), identifier(.zoomIn), identifier(.fit), .space,
            identifier(.left), identifier(.crop), identifier(.markup), identifier(.bookmark), .space,
            identifier(.text), identifier(.search), identifier(.export), identifier(.tools),
        ]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        buttons.map { identifier($0.0) } + [.space, .flexibleSpace]
    }

    func toolbar(
        _ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        guard let (command, symbol) = buttons.first(where: { identifier($0.0) == id }) else { return nil }
        let item: NSToolbarItem
        if command == .tools {
            let menuItem = NSMenuToolbarItem(itemIdentifier: id)
            let menu = NSMenu()
            menu.add(.info)
            menu.add(.overview)
            menu.add(.continuous)
            menu.add(.facing)
            menu.add(.fitWidth)
            menu.add(.right)
            menu.add(.blank)
            menu.add(.bookmark)
            menu.add(.adjustColor)
            menu.add(.removeBackground)
            menu.add(.flipHorizontal)
            menu.add(.flipVertical)
            menu.add(.resetCrop)
            menu.addItem(.separator())
            menu.add(.review)
            menu.add(.pageExport)
            menu.addImageOptions()
            menu.add(.print)
            menuItem.menu = menu
            menuItem.showsIndicator = false
            item = menuItem
        } else {
            item = NSToolbarItem(itemIdentifier: id)
            item.target = controller
            item.action = #selector(WorkspaceController.performCommand(_:))
        }
        item.label = command.title
        item.paletteLabel = command.title
        item.toolTip = command.title
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: command.title)
        item.tag = command.rawValue
        if [.sidebar, .export, .tools].contains(command) { item.visibilityPriority = .high }
        return item
    }
}

extension WorkspaceController: NSToolbarItemValidation {
    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        guard let command = Command(rawValue: item.tag) else { return false }
        if command == .bookmark {
            item.image = NSImage(
                systemSymbolName: model.current?.layer.style.bookmarked == true ? "bookmark.fill" : "bookmark",
                accessibilityDescription: "书签")
        }
        return enabled(command)
    }
}
