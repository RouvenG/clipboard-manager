import Foundation

nonisolated struct AnonymizationEngine: Sendable {
    let vault: EntityVault
    private let ruleDetector = RuleBasedDetector()

    init(vault: EntityVault = EntityVault()) {
        self.vault = vault
    }

    /// Auto-detects tab-separated Excel clipboard tables (preserving `\t` / `\n` grid) or plain prose.
    func anonymizeClipboardText(
        _ text: String,
        config: AnonymizationConfig
    ) async throws -> AnonymizationResult {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        if Self.looksLikeTSVTable(normalized) {
            return try await anonymizeTSVTable(normalized, config: config)
        }
        return try await anonymizeText(text, config: config)
    }

    private static func looksLikeTSVTable(_ text: String) -> Bool {
        guard text.contains("\t") else { return false }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true)
        return lines.contains { $0.contains("\t") }
    }

    private func anonymizeTSVTable(
        _ text: String,
        config: AnonymizationConfig
    ) async throws -> AnonymizationResult {
        let hasTrailingNewline = text.hasSuffix("\n")
        var lines = text.components(separatedBy: "\n")
        if hasTrailingNewline, lines.last == "" {
            lines.removeLast()
        }
        let grid = lines.map { $0.components(separatedBy: "\t") }
        guard !grid.isEmpty else {
            return AnonymizationResult(output: text, replacementsCount: 0, detectedSpans: [])
        }

        let skipHeaderRow = grid.count > 1 && Self.looksLikeHeaderRow(grid[0])
        let startRow = skipHeaderRow ? 1 : 0
        let maxCols = grid.map(\.count).max() ?? 0

        var totalReplacements = 0
        var allSpans: [DetectedSpan] = []
        var outputGrid = grid

        for col in 0..<maxCols {
            let header = skipHeaderRow && col < grid[0].count
                ? grid[0][col].trimmingCharacters(in: .whitespacesAndNewlines)
                : nil

            var uniqueValues: [String] = []
            var seen = Set<String>()
            for row in startRow..<grid.count where col < grid[row].count {
                let val = grid[row][col]
                let trimmed = val.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, Double(trimmed.replacingOccurrences(of: ",", with: ".")) == nil else {
                    continue
                }
                if seen.insert(val).inserted {
                    uniqueValues.append(val)
                }
            }

            var mapping: [String: AnonymizationResult] = [:]
            for val in uniqueValues {
                try Task.checkCancellation()
                let res = try await anonymizeText(
                    val,
                    config: config,
                    columnHeader: (header?.isEmpty == false) ? header : nil
                )
                mapping[val] = res
            }

            for row in startRow..<grid.count where col < grid[row].count {
                let original = grid[row][col]
                if let res = mapping[original] {
                    outputGrid[row][col] = res.output
                    totalReplacements += res.replacementsCount
                    allSpans.append(contentsOf: res.detectedSpans)
                }
            }
        }

        var joined = outputGrid.map { $0.joined(separator: "\t") }.joined(separator: "\n")
        if hasTrailingNewline { joined += "\n" }

        return AnonymizationResult(
            output: joined,
            replacementsCount: totalReplacements,
            detectedSpans: allSpans
        )
    }

    private static func looksLikeHeaderRow(_ row: [String]) -> Bool {
        let nonEmpty = row.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !nonEmpty.isEmpty else { return false }
        return nonEmpty.allSatisfy { cell in
            cell.count <= 32
                && !cell.contains("@")
                && !cell.contains("://")
                && Double(cell.replacingOccurrences(of: ",", with: ".")) == nil
        }
    }

    func anonymizeText(
        _ text: String,
        config: AnonymizationConfig,
        columnHeader: String? = nil
    ) async throws -> AnonymizationResult {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return AnonymizationResult(output: text, replacementsCount: 0, detectedSpans: [])
        }

        let pieces = Self.splitPreservingSeparators(text, maxChunkLength: 1600)
        var outputBuilder = ""
        outputBuilder.reserveCapacity(text.count)

        var totalReplacements = 0
        var allSpans: [DetectedSpan] = []

        for piece in pieces {
            try Task.checkCancellation()
            let chunkResult = try await anonymizeChunk(
                piece.content,
                config: config,
                columnHeader: columnHeader
            )
            outputBuilder += chunkResult.output
            outputBuilder += piece.trailingSeparator
            totalReplacements += chunkResult.replacementsCount
            allSpans.append(contentsOf: chunkResult.detectedSpans)
        }

        return AnonymizationResult(
            output: outputBuilder,
            replacementsCount: totalReplacements,
            detectedSpans: allSpans
        )
    }

    private func anonymizeChunk(
        _ chunk: String,
        config: AnonymizationConfig,
        columnHeader: String?
    ) async throws -> AnonymizationResult {
        guard !chunk.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return AnonymizationResult(output: chunk, replacementsCount: 0, detectedSpans: [])
        }

        let neverRedact = config.normalizedNeverRedactSet
        let protectedTokens = await vault.activePlaceholders()
        let protectedLower = Set(protectedTokens.map { $0.lowercased() })

        let vaultSpans = (await vault.knownSpans()).filter {
            config.enabledCategories.contains($0.category)
                && !neverRedact.contains($0.text.lowercased())
                && !protectedLower.contains($0.text.lowercased())
        }

        if config.backend == .rulesOnly {
            let ruleSpans = ruleDetector.detect(
                in: chunk,
                config: config,
                includeNLTagger: true,
                protectedTokens: protectedTokens
            )
            return await SpanReplacer.apply(
                to: chunk,
                spans: vaultSpans + ruleSpans,
                style: config.replacementStyle,
                vault: vault,
                neverRedact: neverRedact,
                protectedTokens: protectedTokens
            )
        }

        var workingText = chunk
        var totalReplacements = 0
        var detectedSpans: [DetectedSpan] = []

        var deterministicSpans = vaultSpans
        if config.useRulePrePass {
            deterministicSpans.append(
                contentsOf: ruleDetector.detect(
                    in: workingText,
                    config: config,
                    includeNLTagger: config.useNLTaggerInPrePass,
                    protectedTokens: protectedTokens
                )
            )
        }

        if !deterministicSpans.isEmpty {
            let preResult = await SpanReplacer.apply(
                to: workingText,
                spans: deterministicSpans,
                style: config.replacementStyle,
                vault: vault,
                neverRedact: neverRedact,
                protectedTokens: protectedTokens
            )
            workingText = preResult.output
            totalReplacements += preResult.replacementsCount
            detectedSpans.append(contentsOf: preResult.detectedSpans)
        }

        let updatedProtected = await vault.activePlaceholders()
        let updatedProtectedLower = Set(updatedProtected.map { $0.lowercased() })

        let provider: any LocalLLMProvider
        switch config.backend {
        case .ollama:
            provider = OllamaClient(baseURL: config.ollamaBaseURL, model: config.ollamaModel)
        case .appleIntelligence:
            provider = AppleIntelligenceProvider()
        case .rulesOnly:
            return AnonymizationResult(
                output: workingText,
                replacementsCount: totalReplacements,
                detectedSpans: detectedSpans
            )
        }

        let llmSpans = try await provider.detectEntities(
            in: workingText,
            categories: config.enabledCategories,
            strictMode: config.strictMode,
            preserveStandardAcronyms: config.preserveStandardAcronyms,
            columnHeader: columnHeader,
            customInstructions: config.customInstructions
        )

        let filteredSpans = llmSpans.filter { span in
            let trimmed = span.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return false }
            guard config.enabledCategories.contains(span.category) else { return false }
            guard !SpanReplacer.isPlaceholderToken(trimmed) else { return false }
            let lower = trimmed.lowercased()
            guard !neverRedact.contains(lower) else { return false }
            guard !updatedProtectedLower.contains(lower) else { return false }
            if config.preserveStandardAcronyms && RuleBasedDetector.standardSafeAcronyms.contains(trimmed.uppercased()) {
                return false
            }
            return true
        }

        if !filteredSpans.isEmpty {
            let llmResult = await SpanReplacer.apply(
                to: workingText,
                spans: filteredSpans,
                style: config.replacementStyle,
                vault: vault,
                neverRedact: neverRedact,
                protectedTokens: updatedProtected
            )
            workingText = llmResult.output
            totalReplacements += llmResult.replacementsCount
            detectedSpans.append(contentsOf: llmResult.detectedSpans)
        }

        return AnonymizationResult(
            output: workingText,
            replacementsCount: totalReplacements,
            detectedSpans: detectedSpans
        )
    }

    private struct ChunkPiece {
        let content: String
        let trailingSeparator: String
    }

    private static func splitPreservingSeparators(_ text: String, maxChunkLength: Int) -> [ChunkPiece] {
        guard text.count > maxChunkLength else {
            return [ChunkPiece(content: text, trailingSeparator: "")]
        }

        let paragraphs = splitWithDelimiter(text, delimiter: "\n\n")
        var pieces: [ChunkPiece] = []
        var buffer = ""
        var bufferSeparator = ""

        func flushBuffer() {
            if !buffer.isEmpty || !bufferSeparator.isEmpty {
                pieces.append(ChunkPiece(content: buffer, trailingSeparator: bufferSeparator))
                buffer = ""
                bufferSeparator = ""
            }
        }

        for para in paragraphs {
            if para.content.count > maxChunkLength {
                flushBuffer()
                let lines = splitWithDelimiter(para.content, delimiter: "\n")
                for (idx, line) in lines.enumerated() {
                    let isLastLine = idx == lines.count - 1
                    let sep = isLastLine ? para.trailingSeparator : line.trailingSeparator
                    if !buffer.isEmpty && (buffer.count + bufferSeparator.count + line.content.count > maxChunkLength) {
                        flushBuffer()
                    }
                    if buffer.isEmpty {
                        buffer = line.content
                        bufferSeparator = sep
                    } else {
                        buffer += bufferSeparator + line.content
                        bufferSeparator = sep
                    }
                    if buffer.count > maxChunkLength { flushBuffer() }
                }
                flushBuffer()
                continue
            }

            if !buffer.isEmpty && (buffer.count + bufferSeparator.count + para.content.count > maxChunkLength) {
                flushBuffer()
            }

            if buffer.isEmpty {
                buffer = para.content
                bufferSeparator = para.trailingSeparator
            } else {
                buffer += bufferSeparator + para.content
                bufferSeparator = para.trailingSeparator
            }
        }

        flushBuffer()
        return pieces.isEmpty ? [ChunkPiece(content: text, trailingSeparator: "")] : pieces
    }

    private static func splitWithDelimiter(_ text: String, delimiter: String) -> [ChunkPiece] {
        var result: [ChunkPiece] = []
        var currentStart = text.startIndex
        while currentStart < text.endIndex {
            if let range = text.range(of: delimiter, range: currentStart..<text.endIndex) {
                result.append(ChunkPiece(content: String(text[currentStart..<range.lowerBound]), trailingSeparator: delimiter))
                currentStart = range.upperBound
            } else {
                result.append(ChunkPiece(content: String(text[currentStart..<text.endIndex]), trailingSeparator: ""))
                currentStart = text.endIndex
            }
        }
        if result.isEmpty { result.append(ChunkPiece(content: "", trailingSeparator: "")) }
        return result
    }
}
