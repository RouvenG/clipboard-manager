#if DEBUG
import AppKit

/// Debug builds only: lets scripts drive the shelf without screen recording or Accessibility, e.g.
/// `Scripts/debug-command.swift show`. Commands arrive as distributed notifications.
final class DebugHooks {
    static let notificationName = Notification.Name("io.github.rouveng.clipshelf.debug")

    private let shelf: ShelfController
    private let cheatsheets: CheatsheetController
    private var observer: NSObjectProtocol?

    init(shelf: ShelfController, cheatsheets: CheatsheetController) {
        self.shelf = shelf
        self.cheatsheets = cheatsheets
        observer = DistributedNotificationCenter.default().addObserver(
            forName: Self.notificationName, object: nil, queue: .main
        ) { [weak self] note in
            guard let command = note.object as? String else { return }
            MainActor.assumeIsolated { self?.handle(command) }
        }
    }

    private func handle(_ command: String) {
        let parts = command.split(separator: ":", maxSplits: 1).map(String.init)
        let argument = parts.count > 1 ? parts[1] : ""
        let model = shelf.model

        switch parts.first {
        case "show": shelf.show()
        case "hide": shelf.hide()
        case "type": model.activeQuery += argument
        case "draft": model.draft = argument
        case "name": model.draftName = argument
        case "key": sendKey(argument)
        case "snapshot": snapshot(to: argument)
        case "drop": drop(argument)
        case "state": writeState(to: argument)
        case "settings": snapshotSettings(to: argument)
        case "cheats": cheatsheets.show()
        case "cheatsquery": cheatsheets.model.query = argument
        case "cheatsheet": cheatsheets.model.sheetIndex = Int(argument) ?? 0
        case "cheatsnapshot": snapshot(cheatsheets.panel?.contentView, to: argument)
        default: NSLog("ClipShelf debug: unknown command \(command)")
        }
    }

    /// `key:<keyCode>[,cmd][,shift]`
    private func sendKey(_ spec: String) {
        let tokens = spec.split(separator: ",").map(String.init)
        guard let code = tokens.first.flatMap(UInt16.init) else { return }
        var flags: NSEvent.ModifierFlags = []
        if tokens.contains("cmd") { flags.insert(.command) }
        if tokens.contains("shift") { flags.insert(.shift) }
        let characters = tokens.first { $0.hasPrefix("char=") }.map { String($0.dropFirst(5)) } ?? ""
        guard let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
            windowNumber: shelf.panel?.windowNumber ?? 0, context: nil,
            characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
        ) else { return }
        _ = shelf.model.handleKey(event)
    }

    /// `drop:<visible card index>,<tab index>[,copy]` runs the same path as dragging a card onto a tab.
    private func drop(_ spec: String) {
        let tokens = spec.split(separator: ",").map(String.init)
        let model = shelf.model
        guard tokens.count >= 2, let itemIndex = Int(tokens[0]), let tabIndex = Int(tokens[1]),
              model.visibleItems.indices.contains(itemIndex), model.tabs.indices.contains(tabIndex) else { return }
        model.draggedItemID = model.visibleItems[itemIndex].id
        model.dropDraggedItem(on: model.tabs[tabIndex], copy: tokens.contains("copy"))
    }

    private func snapshot(to path: String) {
        snapshot(shelf.panel?.contentView, to: path)
    }

    private func snapshot(_ view: NSView?, to path: String) {
        guard let view, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    /// `settings:<png path>` opens Settings and snapshots it once SwiftUI has laid it out.
    private func snapshotSettings(to path: String) {
        shelf.onOpenSettings()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            guard let view = NSApp.windows.first(where: { $0.title == "ClipShelf Settings" })?.contentView,
                  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
    }

    private func writeState(to path: String) {
        let model = shelf.model
        let state: [String: Any] = [
            "visible": shelf.isVisible,
            "mode": "\(model.mode)",
            "query": model.query,
            "filter": model.filter.rawValue,
            "tab": model.title(of: model.tab),
            "selectedIndex": model.selectedIndex,
            "items": model.visibleItems.prefix(12).map { "\($0.kind.rawValue): \(($0.text ?? "<image>").prefix(60))" },
            "menu": model.mode == .transforms ? model.visibleTransforms.map(\.name) : model.visibleBoards.map(\.name),
            "menuIndex": model.menuIndex,
            "status": model.status ?? "",
            "draft": model.draft,
            "names": model.visibleItems.prefix(12).map { $0.title ?? "" },
            "boards": model.visibleItems.prefix(12).map { $0.pinboards.sorted { $0.sortIndex < $1.sortIndex }.map(\.name) },
            "boardColors": model.boards.map { "\($0.name): \($0.color.name)" },
            "pasteboard": NSPasteboard.general.string(forType: .string) ?? "",
            "accessibility": AccessibilityPermission.isGranted,
            "pasteboardAccess": PasteboardAccess.description,
            "shelfShortcut": Preferences.shared.shelfShortcut.displayString,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: state, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: URL(fileURLWithPath: path))
        }
    }
}
#endif
