import Foundation

nonisolated struct SpanReplacer: Sendable {
    private static let placeholderRegex = try? NSRegularExpression(
        pattern: #"\[(?:[A-Z]+(?:_\d+)?|REDACTED)\]"#,
        options: []
    )

    static func isPlaceholderToken(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let regex = placeholderRegex else { return false }
        let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
        guard let match = regex.firstMatch(in: trimmed, options: [], range: range) else {
            return false
        }
        return match.range.location == 0 && match.range.length == range.length
    }

    static func apply(
        to text: String,
        spans: [DetectedSpan],
        style: ReplacementStyle,
        vault: EntityVault,
        neverRedact: Set<String>,
        protectedTokens: Set<String> = []
    ) async -> AnonymizationResult {
        guard !text.isEmpty, !spans.isEmpty else {
            return AnonymizationResult(output: text, replacementsCount: 0, detectedSpans: [])
        }

        let protectedLower = Set(protectedTokens.map { $0.lowercased() })

        var uniqueByText: [String: DetectedSpan] = [:]
        for span in spans {
            let trimmed = span.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            guard !isPlaceholderToken(trimmed) else { continue }
            let key = trimmed.lowercased()
            guard !neverRedact.contains(key) else { continue }
            guard !protectedLower.contains(key) else { continue }

            let cleanedSpan = DetectedSpan(text: trimmed, category: span.category, source: span.source)
            if let existing = uniqueByText[key] {
                if existing.category == .other && cleanedSpan.category != .other {
                    uniqueByText[key] = cleanedSpan
                }
            } else {
                uniqueByText[key] = cleanedSpan
            }
        }

        let sortedSpans = uniqueByText.values.sorted {
            if $0.text.count != $1.text.count {
                return $0.text.count > $1.text.count
            }
            return $0.text < $1.text
        }

        // Protect existing bracketed placeholders AND existing mock values from re-replacement.
        var occupiedRanges: [Range<String.Index>] = []
        if let regex = placeholderRegex {
            let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
            for match in regex.matches(in: text, options: [], range: nsRange) {
                if let range = Range(match.range, in: text) {
                    occupiedRanges.append(range)
                }
            }
        }
        for token in protectedTokens where !token.isEmpty {
            var searchStart = text.startIndex
            while searchStart < text.endIndex,
                  let foundRange = text.range(of: token, options: [], range: searchStart..<text.endIndex) {
                searchStart = foundRange.upperBound
                if hasSafeBoundaries(in: text, range: foundRange, needle: token) {
                    occupiedRanges.append(foundRange)
                }
            }
        }

        struct PlannedReplacement {
            let range: Range<String.Index>
            let originalSlice: String
            let span: DetectedSpan
        }

        var accepted: [PlannedReplacement] = []
        var matchedSpans: [DetectedSpan] = []

        for span in sortedSpans {
            let needle = span.text
            var searchStart = text.startIndex
            var spanMatchedAtLeastOnce = false

            while searchStart < text.endIndex,
                  let foundRange = text.range(of: needle, options: [.caseInsensitive], range: searchStart..<text.endIndex) {
                searchStart = foundRange.upperBound

                guard hasSafeBoundaries(in: text, range: foundRange, needle: needle) else {
                    continue
                }
                guard !overlapsAny(foundRange, occupiedRanges) else {
                    continue
                }

                occupiedRanges.append(foundRange)
                accepted.append(
                    PlannedReplacement(
                        range: foundRange,
                        originalSlice: String(text[foundRange]),
                        span: span
                    )
                )
                spanMatchedAtLeastOnce = true
            }

            if spanMatchedAtLeastOnce {
                matchedSpans.append(span)
            }
        }

        guard !accepted.isEmpty else {
            return AnonymizationResult(output: text, replacementsCount: 0, detectedSpans: [])
        }

        let forwardOrdered = accepted.sorted { $0.range.lowerBound < $1.range.lowerBound }
        var replacementsWithTokens: [(range: Range<String.Index>, token: String)] = []
        replacementsWithTokens.reserveCapacity(forwardOrdered.count)

        for item in forwardOrdered {
            let token = await vault.placeholder(
                for: item.originalSlice,
                category: item.span.category,
                style: style
            )
            replacementsWithTokens.append((range: item.range, token: token))
        }

        var output = text
        for item in replacementsWithTokens.reversed() {
            output.replaceSubrange(item.range, with: item.token)
        }

        return AnonymizationResult(
            output: output,
            replacementsCount: replacementsWithTokens.count,
            detectedSpans: matchedSpans
        )
    }

    private static func hasSafeBoundaries(
        in text: String,
        range: Range<String.Index>,
        needle: String
    ) -> Bool {
        if let firstChar = needle.first, isWordCharacter(firstChar) {
            if range.lowerBound > text.startIndex {
                let prevIndex = text.index(before: range.lowerBound)
                if isWordCharacter(text[prevIndex]) {
                    return false
                }
            }
        }
        if let lastChar = needle.last, isWordCharacter(lastChar) {
            if range.upperBound < text.endIndex {
                if isWordCharacter(text[range.upperBound]) {
                    return false
                }
            }
        }
        return true
    }

    private static func isWordCharacter(_ character: Character) -> Bool {
        character.unicodeScalars.contains { CharacterSet.alphanumerics.contains($0) }
    }

    private static func overlapsAny(_ candidate: Range<String.Index>, _ existing: [Range<String.Index>]) -> Bool {
        for range in existing where candidate.overlaps(range) {
            return true
        }
        return false
    }
}
