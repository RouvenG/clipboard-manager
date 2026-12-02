import Foundation

/// A cheatsheet parsed from a Markdown file: `# Title`, `## Section` headings and list items of the form
/// ``- `command` what it does``.
struct Cheatsheet: Identifiable, Equatable {
    struct Entry: Identifiable, Equatable {
        var id: String { "\(section)|\(command)|\(detail)" }
        let section: String
        let command: String
        let detail: String

        func matches(_ words: [String]) -> Bool {
            let haystack = "\(command) \(detail) \(section)".folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            return words.allSatisfy { haystack.contains($0) }
        }
    }

    let id: String
    let title: String
    let fileURL: URL?
    let entries: [Entry]

    var sections: [(title: String, entries: [Entry])] {
        var order: [String] = []
        var grouped: [String: [Entry]] = [:]
        for entry in entries {
            if grouped[entry.section] == nil { order.append(entry.section) }
            grouped[entry.section, default: []].append(entry)
        }
        return order.map { ($0, grouped[$0] ?? []) }
    }

    func entries(matching query: String) -> [Entry] {
        let words = query
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
        guard !words.isEmpty else { return entries }
        return entries.filter { $0.matches(words) }
    }

    static func parse(_ markdown: String, id: String, fileURL: URL? = nil) -> Cheatsheet {
        var title: String?
        var section = ""
        var entries: [Entry] = []
        var inCodeFence = false

        for rawLine in markdown.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") {
                inCodeFence.toggle()
                continue
            }
            if inCodeFence { continue }

            if line.hasPrefix("## ") {
                section = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("# ") {
                if title == nil { title = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces) }
            } else if let item = listItemBody(line), let entry = parseEntry(item, section: section) {
                entries.append(entry)
            }
        }
        return Cheatsheet(id: id, title: title ?? id, fileURL: fileURL, entries: entries)
    }

    private static func listItemBody(_ line: String) -> String? {
        for marker in ["- ", "* ", "+ "] where line.hasPrefix(marker) {
            return String(line.dropFirst(marker.count))
        }
        return nil
    }

    /// ``- `cmd` detail`` (separators like `—`, `-` or `:` after the command are dropped). Items without a
    /// leading code span use `command — detail` or `command: detail`, or become a command without detail.
    static func parseEntry(_ item: String, section: String) -> Entry? {
        let item = item.trimmingCharacters(in: .whitespaces)
        guard !item.isEmpty else { return nil }

        if item.hasPrefix("`") {
            let ticks = item.prefix { $0 == "`" }
            let rest = item.dropFirst(ticks.count)
            if let close = rest.range(of: String(ticks)) {
                let command = rest[..<close.lowerBound].trimmingCharacters(in: .whitespaces)
                let detail = stripSeparator(String(rest[close.upperBound...]))
                guard !command.isEmpty else { return nil }
                return Entry(section: section, command: command, detail: detail)
            }
        }

        for separator in [" — ", " – ", " - ", ": "] {
            if let range = item.range(of: separator) {
                let command = item[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
                let detail = item[range.upperBound...].trimmingCharacters(in: .whitespaces)
                if !command.isEmpty { return Entry(section: section, command: command, detail: detail) }
            }
        }
        return Entry(section: section, command: item, detail: "")
    }

    private static func stripSeparator(_ text: String) -> String {
        var trimmed = text.trimmingCharacters(in: .whitespaces)
        for separator in ["—", "–", "-", ":"] where trimmed.hasPrefix(separator) {
            trimmed = String(trimmed.dropFirst(separator.count)).trimmingCharacters(in: .whitespaces)
            break
        }
        return trimmed
    }
}

/// Loads `.md` cheatsheets from the Cheatsheets folder and seeds the starter sheets once.
enum CheatsheetLibrary {
    static let fileExtensions: Set<String> = ["md", "markdown"]

    static func load(from directory: URL = AppPaths.cheatsheetsDirectory) -> [Cheatsheet] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files
            .filter { fileExtensions.contains($0.pathExtension.lowercased()) && !$0.lastPathComponent.hasPrefix(".") }
            .sorted {
                $0.deletingPathExtension().lastPathComponent
                    .localizedStandardCompare($1.deletingPathExtension().lastPathComponent) == .orderedAscending
            }
            .compactMap { url in
                guard let content = try? String(contentsOf: url, encoding: .utf8) else { return nil }
                return Cheatsheet.parse(content, id: url.deletingPathExtension().lastPathComponent, fileURL: url)
            }
    }

    /// Seeds once per folder (a hidden marker file, not a preference, so test instances with their own data
    /// folder don't stop the real one from seeding). Deleted starter sheets stay deleted.
    static func seedIfNeeded(in directory: URL = AppPaths.cheatsheetsDirectory) {
        let marker = directory.appendingPathComponent(".seeded")
        guard !FileManager.default.fileExists(atPath: marker.path) else { return }
        for (name, content) in starterSheets {
            let url = directory.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: url.path) {
                try? content.write(to: url, atomically: true, encoding: .utf8)
            }
        }
        FileManager.default.createFile(atPath: marker.path, contents: nil)
    }

    /// Writes a new sheet from the template and returns its file, picking a free name.
    static func createSheet(in directory: URL = AppPaths.cheatsheetsDirectory) throws -> URL {
        var url = directory.appendingPathComponent("New Cheatsheet.md")
        var counter = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = directory.appendingPathComponent("New Cheatsheet \(counter).md")
            counter += 1
        }
        try template.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    static let template = """
    # New Cheatsheet

    One sheet per file. `## Section` groups entries, each list item is a command in backticks followed by what it does.

    ## Section

    - `command --flag` What it does
    - `another command` What this one does
    """

    static let starterSheets: [(String, String)] = [("Vim.md", vim), ("gcloud.md", gcloud)]

    static let vim = """
    # Vim

    ## Modes
    - `i` Insert before the cursor
    - `a` Insert after the cursor
    - `I` Insert at the start of the line
    - `A` Insert at the end of the line
    - `o` Open a new line below
    - `O` Open a new line above
    - `v` Visual mode (characters)
    - `V` Visual mode (lines)
    - `Ctrl-v` Visual block mode
    - `Esc` Back to normal mode

    ## Move
    - `h j k l` Left, down, up, right
    - `w` Next word start
    - `b` Previous word start
    - `e` Next word end
    - `0` Start of line
    - `^` First non-blank character
    - `$` End of line
    - `gg` First line
    - `G` Last line
    - `42G` Go to line 42
    - `%` Jump to the matching bracket
    - `Ctrl-d` Half page down
    - `Ctrl-u` Half page up
    - `f x` Jump to the next x on the line
    - `t x` Jump to just before the next x

    ## Edit
    - `x` Delete the character
    - `dd` Delete (cut) the line
    - `dw` Delete to the next word
    - `D` Delete to the end of the line
    - `ciw` Change the inner word
    - `ci"` Change inside quotes
    - `cc` Change the whole line
    - `r x` Replace the character with x
    - `J` Join the line below
    - `>>` Indent the line
    - `<<` Outdent the line
    - `.` Repeat the last change
    - `u` Undo
    - `Ctrl-r` Redo

    ## Copy and paste
    - `yy` Yank (copy) the line
    - `yiw` Yank the inner word
    - `p` Paste after the cursor
    - `P` Paste before the cursor
    - `"+y` Yank to the system clipboard
    - `"+p` Paste from the system clipboard

    ## Search and replace
    - `/pattern` Search forward
    - `?pattern` Search backward
    - `n` Next match
    - `N` Previous match
    - `*` Search the word under the cursor
    - `:%s/old/new/g` Replace all in the file
    - `:%s/old/new/gc` Replace all, confirming each
    - `:noh` Clear search highlighting

    ## Files and windows
    - `:w` Save
    - `:q` Quit
    - `:wq` Save and quit
    - `:q!` Quit without saving
    - `:e path` Open a file
    - `:sp` Split horizontally
    - `:vsp` Split vertically
    - `Ctrl-w w` Next window
    - `:bn` Next buffer
    - `:bp` Previous buffer
    """

    static let gcloud = """
    # gcloud

    ## Auth and config
    - `gcloud auth login` Sign in with your user account
    - `gcloud auth application-default login` Credentials for local SDKs and tools
    - `gcloud auth list` Show signed-in accounts
    - `gcloud config list` Show the active configuration
    - `gcloud config set project PROJECT_ID` Switch the default project
    - `gcloud config set compute/region europe-west1` Set the default region
    - `gcloud config configurations list` List named configurations
    - `gcloud config configurations activate NAME` Switch configuration

    ## Projects
    - `gcloud projects list` List projects you can access
    - `gcloud projects describe PROJECT_ID` Show project details
    - `gcloud services list --enabled` List enabled APIs
    - `gcloud services enable run.googleapis.com` Enable an API

    ## Compute Engine
    - `gcloud compute instances list` List VMs
    - `gcloud compute ssh INSTANCE --zone ZONE` SSH into a VM
    - `gcloud compute instances start INSTANCE --zone ZONE` Start a VM
    - `gcloud compute instances stop INSTANCE --zone ZONE` Stop a VM

    ## Cloud Run
    - `gcloud run services list` List services
    - `gcloud run deploy SERVICE --source .` Build and deploy from the current folder
    - `gcloud run deploy SERVICE --image IMAGE --region REGION` Deploy an image
    - `gcloud run services describe SERVICE --region REGION` Show service details
    - `gcloud run services logs read SERVICE --region REGION` Read recent logs

    ## GKE
    - `gcloud container clusters list` List clusters
    - `gcloud container clusters get-credentials CLUSTER --region REGION` Point kubectl at a cluster

    ## Storage
    - `gcloud storage ls` List buckets
    - `gcloud storage ls gs://BUCKET` List objects
    - `gcloud storage cp FILE gs://BUCKET/` Upload a file
    - `gcloud storage cp gs://BUCKET/OBJECT .` Download an object
    - `gcloud storage rm gs://BUCKET/OBJECT` Delete an object

    ## Logs and secrets
    - `gcloud logging read "severity>=ERROR" --limit 20` Recent errors
    - `gcloud secrets list` List secrets
    - `gcloud secrets versions access latest --secret NAME` Read the latest secret value
    """
}
