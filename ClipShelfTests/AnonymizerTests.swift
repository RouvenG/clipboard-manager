import Foundation
import Testing
@testable import ClipShelf

@Suite("ClipShelf Anonymizer Tests")
struct AnonymizerTests {
    @Test("Mock values replace entities consistently and support exact round-trip de-anonymization")
    func mockValuesConsistencyAndRoundTrip() async throws {
        let vault = EntityVault()
        let engine = AnonymizationEngine(vault: vault)
        var config = AnonymizationConfig()
        config.backend = .rulesOnly
        config.replacementStyle = .mockValues

        let input = """
        Contact Dr. Sarah Weber (sarah.weber@example-pharma.test) at Activoris regarding KEYNOTE-189 (NCT04829102).
        Follow up with Activoris on 2026-03-14.
        """
        let result = try await engine.anonymizeClipboardText(input, config: config)

        #expect(!result.output.contains("sarah.weber@example-pharma.test"))
        #expect(!result.output.contains("Activoris"))
        #expect(!result.output.contains("KEYNOTE-189"))
        #expect(!result.output.contains("NCT04829102"))
        #expect(result.output.contains("contact1@example.test"))
        #expect(result.output.contains("Helios BioTech"))

        // Activoris appears twice and must get the exact same mock value both times
        let heliosOccurrences = result.output.components(separatedBy: "Helios BioTech").count - 1
        #expect(heliosOccurrences == 2)

        // Round-trip de-anonymize back to original
        let restored = await vault.deAnonymize(result.output)
        #expect(restored.contains("sarah.weber@example-pharma.test"))
        #expect(restored.contains("Activoris"))
        #expect(restored.contains("KEYNOTE-189"))
        #expect(restored.contains("NCT04829102"))
    }

    @Test("Consistent [TAG_1] placeholders and vaultTokenCount round-trip")
    func consistentPlaceholdersAndTokenCount() async throws {
        let vault = EntityVault()
        let engine = AnonymizationEngine(vault: vault)
        var config = AnonymizationConfig()
        config.backend = .rulesOnly
        config.replacementStyle = .consistentPlaceholders

        let input = "Email sarah.weber@example-pharma.test and partner Activoris."
        let result = try await engine.anonymizeClipboardText(input, config: config)
        #expect(result.output.contains("[EMAIL_1]"))
        #expect(result.output.contains("[ORG_1]"))

        let tokenCount = await vault.mappedTokenCount(in: result.output)
        #expect(tokenCount == 2)

        let restored = await vault.deAnonymize(result.output)
        #expect(restored == input)
    }

    @Test("Protected mock tokens are never double-anonymized")
    func protectedTokensPreventDoubleReplacement() async {
        let vault = EntityVault()
        _ = await vault.placeholder(for: "Activoris", category: .organization, style: .mockValues)
        let protected = await vault.activePlaceholders()
        #expect(protected.contains("Helios BioTech"))

        let text = "Helios BioTech reviewed contact1@example.test."
        let spans = [
            DetectedSpan(text: "Helios BioTech", category: .organization, source: .llm),
            DetectedSpan(text: "contact1@example.test", category: .email, source: .rules)
        ]

        let res = await SpanReplacer.apply(
            to: text,
            spans: spans,
            style: .mockValues,
            vault: vault,
            neverRedact: [],
            protectedTokens: protected
        )
        #expect(res.output.contains("Helios BioTech"))
        #expect(!res.output.contains("Aurelia Labs"))
    }

    @Test("TSV Excel clipboard tables preserve tabs, newlines, and header row")
    func tsvClipboardTablePreservesStructure() async throws {
        let vault = EntityVault()
        let engine = AnonymizationEngine(vault: vault)
        var config = AnonymizationConfig()
        config.backend = .rulesOnly
        config.replacementStyle = .mockValues

        let tsv = "Company\tEmail\tNotes\nActivoris\tsarah@example-pharma.test\tCompliance review with Activoris\n"
        let res = try await engine.anonymizeClipboardText(tsv, config: config)
        let lines = res.output.split(separator: "\n", omittingEmptySubsequences: true)
        #expect(lines.count == 2)
        #expect(lines[0] == "Company\tEmail\tNotes")
        let rowCols = lines[1].components(separatedBy: "\t")
        #expect(rowCols.count == 3)
        #expect(rowCols[0] == "Helios BioTech")
        #expect(rowCols[1] == "contact1@example.test")
        #expect(rowCols[2].contains("Helios BioTech"))
        #expect(rowCols[2].contains("Compliance"))
    }

    @Test("OOV brands, clinical trials, and abbreviations work while preserving GxP/FDA/EMA")
    func oovTrialsAndSafeAcronyms() async throws {
        let vault = EntityVault()
        let engine = AnonymizationEngine(vault: vault)
        var config = AnonymizationConfig()
        config.backend = .rulesOnly
        config.replacementStyle = .consistentPlaceholders

        let input = "NVS and BioNTech reviewed KEYNOTE-189 under GxP, FDA, and EMA guidelines."
        let res = try await engine.anonymizeClipboardText(input, config: config)
        #expect(!res.output.contains("NVS"))
        #expect(!res.output.contains("BioNTech"))
        #expect(!res.output.contains("KEYNOTE-189"))
        #expect(res.output.contains("GxP"))
        #expect(res.output.contains("FDA"))
        #expect(res.output.contains("EMA"))
    }
}
