import Foundation

actor EntityVault {
    private var entriesByStyleAndNormalized: [ReplacementStyle: [String: VaultEntry]] = [:]
    private var countersByStyleAndCategory: [ReplacementStyle: [EntityCategory: Int]] = [:]

    init() {}

    func placeholder(
        for original: String,
        category: EntityCategory,
        style: ReplacementStyle
    ) -> String {
        let trimmed = original.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return original }
        let normalized = trimmed.lowercased()

        switch style {
        case .consistentPlaceholders, .mockValues:
            var styleMap = entriesByStyleAndNormalized[style] ?? [:]
            if var existing = styleMap[normalized] {
                existing.occurrences += 1
                styleMap[normalized] = existing
                entriesByStyleAndNormalized[style] = styleMap
                return existing.placeholder
            }

            var counters = countersByStyleAndCategory[style] ?? [:]
            let nextIndex = (counters[category] ?? 0) + 1
            counters[category] = nextIndex
            countersByStyleAndCategory[style] = counters

            let token: String
            switch style {
            case .consistentPlaceholders:
                token = "[\(category.tagPrefix)_\(nextIndex)]"
            case .mockValues:
                token = MockValueGenerator.generate(for: trimmed, category: category, index: nextIndex)
            case .categoryTags, .redacted:
                token = ""
            }

            let entry = VaultEntry(
                style: style,
                placeholder: token,
                original: trimmed,
                category: category,
                occurrences: 1
            )
            styleMap[normalized] = entry
            entriesByStyleAndNormalized[style] = styleMap
            return token

        case .categoryTags:
            return "[\(category.tagPrefix)]"

        case .redacted:
            return "[REDACTED]"
        }
    }

    func entries(for style: ReplacementStyle? = nil) -> [VaultEntry] {
        let collected: [VaultEntry]
        if let style {
            collected = Array((entriesByStyleAndNormalized[style] ?? [:]).values)
        } else {
            collected = entriesByStyleAndNormalized.values.flatMap(\.values)
        }
        return collected.sorted { lhs, rhs in
            if lhs.style.rawValue != rhs.style.rawValue {
                return lhs.style.rawValue < rhs.style.rawValue
            }
            if lhs.category.rawValue != rhs.category.rawValue {
                return lhs.category.rawValue < rhs.category.rawValue
            }
            let lhsNum = Self.numericSuffix(of: lhs.placeholder) ?? 0
            let rhsNum = Self.numericSuffix(of: rhs.placeholder) ?? 0
            if lhsNum != rhsNum {
                return lhsNum < rhsNum
            }
            return lhs.placeholder < rhs.placeholder
        }
    }

    func activePlaceholders() -> Set<String> {
        var tokens = Set<String>()
        for map in entriesByStyleAndNormalized.values {
            for entry in map.values {
                tokens.insert(entry.placeholder)
            }
        }
        return tokens
    }

    func knownSpans() -> [DetectedSpan] {
        var seen = Set<String>()
        var spans: [DetectedSpan] = []
        for map in entriesByStyleAndNormalized.values {
            for entry in map.values {
                let key = entry.original.lowercased()
                if seen.insert(key).inserted {
                    spans.append(DetectedSpan(text: entry.original, category: entry.category, source: .rules))
                }
            }
        }
        return spans
    }

    func deAnonymize(_ text: String) -> String {
        let allEntries = entries()
        guard !allEntries.isEmpty, !text.isEmpty else {
            return text
        }

        let sortedEntries = allEntries.sorted {
            if $0.placeholder.count != $1.placeholder.count {
                return $0.placeholder.count > $1.placeholder.count
            }
            return $0.placeholder < $1.placeholder
        }

        var output = text
        for entry in sortedEntries {
            if entry.placeholder.hasPrefix("[") && entry.placeholder.hasSuffix("]") {
                output = output.replacingOccurrences(of: entry.placeholder, with: entry.original)
            } else {
                output = Self.replacingWholeToken(entry.placeholder, with: entry.original, in: output)
            }
        }
        return output
    }

    func mappedTokenCount(in text: String) -> Int {
        Self.countMappedTokens(in: text, entries: entries())
    }

    nonisolated static func countMappedTokens(in text: String, entries: [VaultEntry]) -> Int {
        guard !text.isEmpty, !entries.isEmpty else { return 0 }
        var count = 0
        var seen = Set<String>()
        for entry in entries {
            guard seen.insert(entry.placeholder).inserted else { continue }
            if entry.placeholder.hasPrefix("[") && entry.placeholder.hasSuffix("]") {
                if text.contains(entry.placeholder) {
                    count += 1
                }
            } else if containsWholeToken(entry.placeholder, in: text) {
                count += 1
            }
        }
        return count
    }

    func reset() {
        entriesByStyleAndNormalized.removeAll()
        countersByStyleAndCategory.removeAll()
    }

    func exportJSON() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(entries())
    }

    func importJSON(_ data: Data) throws {
        let decoder = JSONDecoder()
        let decoded: [VaultEntry]
        do {
            decoded = try decoder.decode([VaultEntry].self, from: data)
        } catch {
            throw LocalAnonymizerError.invalidVaultData(error.localizedDescription)
        }

        entriesByStyleAndNormalized.removeAll()
        countersByStyleAndCategory.removeAll()

        for entry in decoded {
            let normalized = entry.original.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !normalized.isEmpty else { continue }
            let style = entry.style
            var map = entriesByStyleAndNormalized[style] ?? [:]
            map[normalized] = entry
            entriesByStyleAndNormalized[style] = map

            var counters = countersByStyleAndCategory[style] ?? [:]
            if let num = Self.numericSuffix(of: entry.placeholder) {
                let current = counters[entry.category] ?? 0
                if num > current {
                    counters[entry.category] = num
                }
            } else {
                counters[entry.category] = (counters[entry.category] ?? 0) + 1
            }
            countersByStyleAndCategory[style] = counters
        }
    }

    private nonisolated static func numericSuffix(of placeholder: String) -> Int? {
        let trimmed = placeholder.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        guard let underscore = trimmed.lastIndex(of: "_") else { return nil }
        let suffix = trimmed[trimmed.index(after: underscore)...]
        return Int(suffix)
    }

    private nonisolated static func containsWholeToken(_ needle: String, in text: String) -> Bool {
        var searchStart = text.startIndex
        while searchStart < text.endIndex,
              let range = text.range(of: needle, range: searchStart..<text.endIndex) {
            searchStart = range.upperBound
            if hasWordBoundaries(in: text, range: range, needle: needle) {
                return true
            }
        }
        return false
    }

    private nonisolated static func replacingWholeToken(
        _ needle: String,
        with replacement: String,
        in text: String
    ) -> String {
        var ranges: [Range<String.Index>] = []
        var searchStart = text.startIndex
        while searchStart < text.endIndex,
              let range = text.range(of: needle, range: searchStart..<text.endIndex) {
            searchStart = range.upperBound
            if hasWordBoundaries(in: text, range: range, needle: needle) {
                ranges.append(range)
            }
        }
        guard !ranges.isEmpty else { return text }
        var result = text
        for range in ranges.reversed() {
            result.replaceSubrange(range, with: replacement)
        }
        return result
    }

    private nonisolated static func hasWordBoundaries(
        in text: String,
        range: Range<String.Index>,
        needle: String
    ) -> Bool {
        func isWord(_ ch: Character) -> Bool {
            ch.unicodeScalars.contains { CharacterSet.alphanumerics.contains($0) }
        }
        if let first = needle.first, isWord(first), range.lowerBound > text.startIndex {
            if isWord(text[text.index(before: range.lowerBound)]) {
                return false
            }
        }
        if let last = needle.last, isWord(last), range.upperBound < text.endIndex {
            if isWord(text[range.upperBound]) {
                return false
            }
        }
        return true
    }
}
