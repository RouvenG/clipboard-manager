import AppKit
import Carbon.HIToolbox
import Observation
import SwiftUI

@Observable
final class CheatsheetModel {
    var sheets: [Cheatsheet] = []
    var sheetIndex = 0 { didSet { selectedIndex = 0 } }
    var query = "" { didSet { selectedIndex = 0 } }
    var selectedIndex = 0
    var status: String?

    // Wired by CheatsheetController.
    var onCopy: (String) -> Void = { _ in }
    var onClose: () -> Void = {}

    private let directory: () -> URL

    init(directory: @escaping () -> URL = { AppPaths.cheatsheetsDirectory }) {
        self.directory = directory
    }

    var sheet: Cheatsheet? { sheets.indices.contains(sheetIndex) ? sheets[sheetIndex] : nil }

    var visibleEntries: [Cheatsheet.Entry] { sheet?.entries(matching: query) ?? [] }

    var selectedEntry: Cheatsheet.Entry? {
        let entries = visibleEntries
        return entries.indices.contains(selectedIndex) ? entries[selectedIndex] : nil
    }

    /// Visible entries grouped by section, keeping each entry's position in `visibleEntries` for selection.
    var visibleSections: [(title: String, entries: [(index: Int, entry: Cheatsheet.Entry)])] {
        var order: [String] = []
        var grouped: [String: [(index: Int, entry: Cheatsheet.Entry)]] = [:]
        for (index, entry) in visibleEntries.enumerated() {
            if grouped[entry.section] == nil { order.append(entry.section) }
            grouped[entry.section, default: []].append((index, entry))
        }
        return order.map { ($0, grouped[$0] ?? []) }
    }

    /// Reloads the files, keeping the current sheet selected when it still exists.
    func reload(selecting id: String? = nil) {
        let current = id ?? sheet?.id
        sheets = CheatsheetLibrary.load(from: directory())
        sheetIndex = current.flatMap { id in sheets.firstIndex { $0.id == id } } ?? 0
    }

    func resetForShow() {
        query = ""
        status = nil
        reload()
    }

    func cycleSheet(forward: Bool) {
        guard !sheets.isEmpty else { return }
        sheetIndex = (sheetIndex + (forward ? 1 : sheets.count - 1)) % sheets.count
    }

    func copy(_ entry: Cheatsheet.Entry) {
        onCopy(entry.command)
    }

    func newSheet() {
        do {
            let url = try CheatsheetLibrary.createSheet(in: directory())
            reload(selecting: url.deletingPathExtension().lastPathComponent)
            NSWorkspace.shared.open(url)
            onClose()
        } catch {
            status = "Could not create a sheet: \(error.localizedDescription)"
        }
    }

    func editSheet() {
        guard let url = sheet?.fileURL else { return }
        NSWorkspace.shared.open(url)
        onClose()
    }

    func openFolder() {
        NSWorkspace.shared.open(directory())
        onClose()
    }

    func handleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let command = flags.contains(.command)
        let shift = flags.contains(.shift)
        let count = visibleEntries.count

        switch Int(event.keyCode) {
        case kVK_Escape:
            if query.isEmpty { onClose() } else { query = "" }
            return true
        case kVK_UpArrow:
            selectedIndex = command ? 0 : max(selectedIndex - 1, 0)
            return true
        case kVK_DownArrow:
            selectedIndex = command ? max(count - 1, 0) : min(selectedIndex + 1, max(count - 1, 0))
            return true
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if let entry = selectedEntry { copy(entry) }
            return true
        case kVK_Tab:
            cycleSheet(forward: !shift)
            return true
        default:
            break
        }

        guard command, let characters = event.charactersIgnoringModifiers?.lowercased() else { return false }
        switch characters {
        case "n":
            newSheet()
            return true
        case "o":
            editSheet()
            return true
        default:
            if let digit = Int(characters), (1...9).contains(digit), sheets.indices.contains(digit - 1) {
                sheetIndex = digit - 1
                return true
            }
            return false
        }
    }
}

/// The cheatsheet panel opens at the bottom of the screen or above the shelf. It takes key status for its search
/// field, so opening it closes the shelf and the other way round.
final class CheatsheetController: NSObject, NSWindowDelegate {
    private let monitor: ClipboardMonitor
    private let preferences: Preferences
    let model = CheatsheetModel()
    private(set) var panel: ShelfPanel?
    private var keyMonitor: Any?

    var isVisible: Bool { panel?.isVisible ?? false }

    static let height: CGFloat = 380

    init(monitor: ClipboardMonitor, preferences: Preferences = .shared) {
        self.monitor = monitor
        self.preferences = preferences
        super.init()
        model.onCopy = { [weak self] text in self?.copy(text) }
        model.onClose = { [weak self] in self?.hide() }
    }

    func toggle() {
        isVisible ? hide() : show()
    }

    func show() {
        model.resetForShow()
        let panel = self.panel ?? makePanel()
        self.panel = panel
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        if let visible = screen?.visibleFrame {
            panel.setFrame(Self.frame(in: visible, position: preferences.cheatsheetPosition), display: true)
        }
        panel.makeKeyAndOrderFront(nil)
        installKeyMonitor()
    }

    static func frame(in visible: NSRect, position: CheatsheetPosition) -> NSRect {
        let inset: CGFloat = 8
        let bottom = switch position {
        case .bottom: visible.minY + inset
        case .aboveShelf: visible.minY + inset + ShelfController.height + inset
        }
        let height = min(Self.height, visible.maxY - inset - bottom)
        return NSRect(x: visible.minX + inset, y: bottom, width: visible.width - inset * 2, height: height)
    }

    func hide() {
        removeKeyMonitor()
        panel?.orderOut(nil)
    }

    private func copy(_ text: String) {
        PasteService.write(text: text)
        monitor.skipCurrentChange()
        hide()
    }

    private func makePanel() -> ShelfPanel {
        let panel = ShelfPanel(
            contentRect: NSRect(x: 0, y: 0, width: 1000, height: Self.height),
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovable = false
        panel.animationBehavior = .utilityWindow
        panel.delegate = self

        let hosting = NSHostingView(rootView: CheatsheetView(model: model))
        hosting.sizingOptions = []
        panel.contentView = hosting
        return panel
    }

    func windowDidResignKey(_ notification: Notification) {
        hide()
    }

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let panel = self.panel, event.window === panel else { return event }
            return self.model.handleKey(event) ? nil : event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }
}

struct CheatsheetView: View {
    @Bindable var model: CheatsheetModel
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 10) {
            header
            content
            footer
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.12)))
        .onAppear { searchFocused = true }
    }

    private var header: some View {
        HStack(spacing: 12) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(Array(model.sheets.enumerated()), id: \.element.id) { index, sheet in
                        Button(sheet.title) { model.sheetIndex = index }
                            .buttonStyle(TabButtonStyle(isSelected: index == model.sheetIndex))
                            .help(index < 9 ? "\(sheet.title) (⌘\(index + 1))" : sheet.title)
                    }
                }
            }
            .frame(maxWidth: 520, alignment: .leading)
            .fixedSize(horizontal: true, vertical: false)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(model.sheet.map { "Search \($0.title)" } ?? "Search", text: $model.query)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
            .frame(maxWidth: 360)

            Spacer(minLength: 0)

            HStack(spacing: 2) {
                Button { model.newSheet() } label: { Image(systemName: "plus") }
                    .help("New cheatsheet (⌘N)")
                Button { model.editSheet() } label: { Image(systemName: "pencil") }
                    .help("Edit this sheet's Markdown file (⌘O)")
                    .disabled(model.sheet == nil)
                Button { model.openFolder() } label: { Image(systemName: "folder") }
                    .help("Open the Cheatsheets folder")
            }
            .buttonStyle(.borderless)
        }
    }

    private var content: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 320, maximum: 520), spacing: 18, alignment: .top)],
                          alignment: .leading, spacing: 14) {
                    ForEach(model.visibleSections, id: \.title) { section in
                        VStack(alignment: .leading, spacing: 2) {
                            if !section.title.isEmpty {
                                Text(section.title)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .textCase(.uppercase)
                                    .padding(.bottom, 2)
                            }
                            ForEach(section.entries, id: \.index) { item in
                                CheatsheetRow(entry: item.entry, isSelected: item.index == model.selectedIndex)
                                    .id(item.index)
                                    .onTapGesture {
                                        model.selectedIndex = item.index
                                        model.copy(item.entry)
                                    }
                            }
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            .overlay { if model.visibleEntries.isEmpty { emptyState } }
            .onChange(of: model.selectedIndex) {
                withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(model.selectedIndex) }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Image(systemName: "list.bullet.rectangle").font(.title)
            if model.sheets.isEmpty {
                Text("No cheatsheets yet. ⌘N creates one.")
            } else if model.query.isEmpty {
                Text("This sheet has no entries. ⌘O edits it.")
            } else {
                Text("No matches for \"\(model.query)\"")
            }
        }
        .foregroundStyle(.secondary)
    }

    private var footer: some View {
        HStack(spacing: 14) {
            if let status = model.status {
                Label(status, systemImage: "info.circle")
            }
            Spacer()
            Group {
                Text("↩ or click copies")
                Text("↑↓ select")
                Text("⇥ next sheet")
                Text("⌘N new sheet")
                Text("⌘O edit sheet")
                Text("esc close")
            }
            .foregroundStyle(.secondary)
        }
        .font(.caption)
    }
}

private struct CheatsheetRow: View {
    let entry: Cheatsheet.Entry
    let isSelected: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(entry.command)
                .font(.system(.callout, design: .monospaced).weight(.medium))
                .lineLimit(2)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(.quaternary.opacity(0.7), in: RoundedRectangle(cornerRadius: 5))
            Text(entry.detail)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(isSelected ? AnyShapeStyle(.tint.opacity(0.25)) : AnyShapeStyle(.clear),
                    in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .help("Click to copy \(entry.command)")
    }
}
