import AppKit
import Carbon.HIToolbox
import Foundation
import Testing
@testable import ClipShelf

struct CheatsheetParserTests {
    @Test func parsesTitleSectionsAndEntries() {
        let sheet = Cheatsheet.parse("""
        # Git
        Intro text is ignored.

        ## Branches
        - `git switch -c NAME` Create and switch
        - `git branch -d NAME` — Delete a merged branch

        ## Undo
        * `git restore FILE`: Discard changes
        """, id: "git")

        #expect(sheet.title == "Git")
        #expect(sheet.sections.map(\.title) == ["Branches", "Undo"])
        #expect(sheet.entries == [
            .init(section: "Branches", command: "git switch -c NAME", detail: "Create and switch"),
            .init(section: "Branches", command: "git branch -d NAME", detail: "Delete a merged branch"),
            .init(section: "Undo", command: "git restore FILE", detail: "Discard changes"),
        ])
    }

    @Test func fallsBackToFileNameAndPlainItems() {
        let sheet = Cheatsheet.parse("""
        - ls -la — List all files
        - pwd: Print the folder
        - whoami
        """, id: "shell")

        #expect(sheet.title == "shell")
        #expect(sheet.entries.map(\.command) == ["ls -la", "pwd", "whoami"])
        #expect(sheet.entries.map(\.detail) == ["List all files", "Print the folder", ""])
        #expect(sheet.entries.allSatisfy { $0.section.isEmpty })
    }

    @Test func doubleBackticksKeepInnerBackticksAndFencesAreSkipped() {
        let sheet = Cheatsheet.parse("""
        # Shell
        ```
        - `not` an entry
        ```
        - ``echo `date` `` Print the date
        """, id: "shell")

        #expect(sheet.entries == [.init(section: "", command: "echo `date`", detail: "Print the date")])
    }

    @Test func searchMatchesEveryWordIgnoringCaseAndAccents() {
        let sheet = Cheatsheet.parse("""
        # Vim
        ## Files
        - `:wq` Save and quit
        - `:q!` Quit without saving
        ## Édition
        - `dd` Delete the line
        """, id: "vim")

        #expect(sheet.entries(matching: "QUIT save").map(\.command) == [":wq"])
        #expect(sheet.entries(matching: "edition").map(\.command) == ["dd"])
        #expect(sheet.entries(matching: "  ").count == 3)
        #expect(sheet.entries(matching: "nothing").isEmpty)
    }
}

struct CheatsheetLibraryTests {
    private func makeDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cheats-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func starterSheetsIncludeVimAndGcloud() {
        let vim = Cheatsheet.parse(CheatsheetLibrary.vim, id: "Vim")
        let gcloud = Cheatsheet.parse(CheatsheetLibrary.gcloud, id: "gcloud")

        #expect(vim.title == "Vim")
        #expect(vim.entries.contains { $0.command == ":wq" && $0.detail == "Save and quit" })
        #expect(vim.entries.contains { $0.command == ":%s/old/new/g" })
        #expect(gcloud.entries.contains { $0.command == "gcloud auth login" })
        #expect(gcloud.sections.count >= 5)
        #expect(vim.entries.allSatisfy { !$0.detail.isEmpty } && gcloud.entries.allSatisfy { !$0.detail.isEmpty })
    }

    @Test func seedsOnceWithoutOverwriting() throws {
        let dir = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try "# My Vim\n- `ZZ` Save and quit".write(to: dir.appendingPathComponent("Vim.md"), atomically: true, encoding: .utf8)
        CheatsheetLibrary.seedIfNeeded(in: dir)

        let sheets = CheatsheetLibrary.load(from: dir)
        #expect(sheets.map(\.title) == ["gcloud", "My Vim"])

        try FileManager.default.removeItem(at: dir.appendingPathComponent("gcloud.md"))
        CheatsheetLibrary.seedIfNeeded(in: dir)
        #expect(CheatsheetLibrary.load(from: dir).map(\.title) == ["My Vim"])
    }

    @Test func loadsOnlyMarkdownAndCreatesFreeNames() throws {
        let dir = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try "- `a` b".write(to: dir.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)
        try "- `a` b".write(to: dir.appendingPathComponent(".hidden.md"), atomically: true, encoding: .utf8)

        let first = try CheatsheetLibrary.createSheet(in: dir)
        let second = try CheatsheetLibrary.createSheet(in: dir)

        #expect(first.lastPathComponent == "New Cheatsheet.md")
        #expect(second.lastPathComponent == "New Cheatsheet 2.md")
        let sheets = CheatsheetLibrary.load(from: dir)
        #expect(sheets.map(\.id) == ["New Cheatsheet", "New Cheatsheet 2"])
        #expect(sheets[0].entries.map(\.command) == ["command --flag", "another command"])
    }

    @Test func modelKeepsSelectionInSectionOrder() throws {
        let dir = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try CheatsheetLibrary.vim.write(to: dir.appendingPathComponent("Vim.md"), atomically: true, encoding: .utf8)
        try CheatsheetLibrary.gcloud.write(to: dir.appendingPathComponent("gcloud.md"), atomically: true, encoding: .utf8)

        let model = CheatsheetModel(directory: { dir })
        model.resetForShow()
        #expect(model.sheets.map(\.title) == ["gcloud", "Vim"])

        model.cycleSheet(forward: true)
        #expect(model.sheet?.title == "Vim")
        model.cycleSheet(forward: true)
        #expect(model.sheet?.title == "gcloud")
        model.cycleSheet(forward: false)
        #expect(model.sheet?.title == "Vim")

        model.query = "quit"
        let indices = model.visibleSections.flatMap { $0.entries.map(\.index) }
        #expect(indices == Array(model.visibleEntries.indices))
        model.selectedIndex = 1
        #expect(model.selectedEntry == model.visibleEntries[1])

        var copied: String?
        model.onCopy = { copied = $0 }
        model.copy(try #require(model.selectedEntry))
        #expect(copied == model.visibleEntries[1].command)

        model.reload()
        #expect(model.sheet?.title == "Vim")
    }

    @Test func cheatsheetShortcutPersistsSeparately() throws {
        let suite = "clipshelf.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(Preferences(defaults: defaults).cheatsheetShortcut == .cheatsheetDefault)
        #expect(Shortcut.cheatsheetDefault.modifierFlags == [.option, .command])
        let custom = Shortcut(keyCode: kVK_ANSI_H, modifiers: controlKey | optionKey)
        Preferences(defaults: defaults).cheatsheetShortcut = custom
        #expect(Preferences(defaults: defaults).cheatsheetShortcut == custom)
        #expect(Preferences(defaults: defaults).shelfShortcut == .shelfDefault)
    }
}

struct CheatsheetPositionTests {
    @Test func opensAtTheBottomByDefaultOrAboveTheShelf() throws {
        let suite = "clipshelf.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(Preferences(defaults: defaults).cheatsheetPosition == .bottom)
        Preferences(defaults: defaults).cheatsheetPosition = .aboveShelf
        #expect(Preferences(defaults: defaults).cheatsheetPosition == .aboveShelf)

        let visible = NSRect(x: 0, y: 25, width: 1512, height: 920)
        let bottom = CheatsheetController.frame(in: visible, position: .bottom)
        let above = CheatsheetController.frame(in: visible, position: .aboveShelf)
        #expect(bottom == NSRect(x: 8, y: 33, width: 1496, height: CheatsheetController.height))
        #expect(above.minY == 33 + ShelfController.height + 8)
        #expect(above.maxY <= visible.maxY - 8)
    }
}
