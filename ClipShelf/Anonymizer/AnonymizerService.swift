import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers

@MainActor
@Observable
final class AnonymizerService {
    static let shared = AnonymizerService()

    private static let configDefaultsKey = "ClipShelf.anonymizerConfig.v1"

    var config: AnonymizationConfig {
        didSet { persistConfig() }
    }

    let vault = EntityVault()
    private var engine: AnonymizationEngine { AnonymizationEngine(vault: vault) }

    var ollamaModels: [String] = []
    var ollamaConnected = false
    var isCheckingBackends = false
    var appleIntelligenceAvailable = false
    var appleIntelligenceStatusText = "Checking…"
    var vaultEntries: [VaultEntry] = []

    private var didInitialize = false
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.configDefaultsKey),
           let saved = try? JSONDecoder().decode(AnonymizationConfig.self, from: data) {
            self.config = saved
        } else {
            self.config = AnonymizationConfig()
        }

        let vaultURL = Self.vaultFileURL
        Task {
            if FileManager.default.fileExists(atPath: vaultURL.path),
               let data = try? Data(contentsOf: vaultURL) {
                try? await vault.importJSON(data)
                self.vaultEntries = await vault.entries()
            }
            await refreshBackendsIfNeeded()
        }
    }

    private static var vaultFileURL: URL {
        AppPaths.supportDirectory.appendingPathComponent("AnonymizerVault.json")
    }

    func refreshBackendsIfNeeded() async {
        guard !didInitialize else { return }
        didInitialize = true
        await refreshBackends()
    }

    func refreshBackends() async {
        isCheckingBackends = true
        defer { isCheckingBackends = false }

        let appleStatus = AppleIntelligenceProvider.availabilityStatus()
        appleIntelligenceAvailable = appleStatus.available
        appleIntelligenceStatusText = appleStatus.description

        do {
            let models = try await OllamaClient.listModels(baseURL: config.ollamaBaseURL)
            ollamaModels = models
            ollamaConnected = true

            if config.ollamaModel.isEmpty || !models.contains(config.ollamaModel) {
                if let preferred = Self.pickPreferredModel(from: models) {
                    config.ollamaModel = preferred
                }
            }
        } catch {
            ollamaModels = []
            ollamaConnected = false
        }
    }

    private static func pickPreferredModel(from models: [String]) -> String? {
        let preferred = ["qwen2.5", "qwen3", "llama3", "gemma3", "mistral", "phi"]
        for prefix in preferred {
            if let match = models.first(where: { $0.lowercased().contains(prefix) }) {
                return match
            }
        }
        return models.first
    }

    func anonymize(
        _ text: String,
        strictOverride: Bool? = nil,
        styleOverride: ReplacementStyle? = nil
    ) async throws -> AnonymizationResult {
        var runConfig = config
        if let strictOverride { runConfig.strictMode = strictOverride }
        if let styleOverride { runConfig.replacementStyle = styleOverride }

        let result = try await engine.anonymizeClipboardText(text, config: runConfig)
        await syncVaultToDisk()
        return result
    }

    func deAnonymize(_ text: String) async -> String {
        await vault.deAnonymize(text)
    }

    func vaultTokenCount(in text: String) -> Int {
        EntityVault.countMappedTokens(in: text, entries: vaultEntries)
    }

    func quickRedact(
        term: String,
        category: EntityCategory,
        in currentText: String,
        style: ReplacementStyle
    ) async -> String {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return currentText }

        let exists = config.alwaysRedactTerms.contains {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(trimmed) == .orderedSame
        }
        if !exists {
            config.alwaysRedactTerms.append(trimmed)
        }

        let protected = await vault.activePlaceholders()
        let span = DetectedSpan(text: trimmed, category: category, source: .customRule)
        let result = await SpanReplacer.apply(
            to: currentText,
            spans: [span],
            style: style,
            vault: vault,
            neverRedact: config.normalizedNeverRedactSet,
            protectedTokens: protected
        )
        await syncVaultToDisk()
        return result.output
    }

    func resetVault() {
        Task {
            await vault.reset()
            vaultEntries = []
            try? FileManager.default.removeItem(at: Self.vaultFileURL)
        }
    }

    func exportVaultPanel() {
        Task {
            guard let data = try? await vault.exportJSON() else { return }
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.json]
            panel.nameFieldStringValue = "clipshelf_anonymizer_vault.json"
            if panel.runModal() == .OK, let url = panel.url {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    func importVaultPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url,
           let data = try? Data(contentsOf: url) {
            Task {
                try? await vault.importJSON(data)
                await syncVaultToDisk()
            }
        }
    }

    private func syncVaultToDisk() async {
        let entries = await vault.entries()
        vaultEntries = entries
        if let data = try? await vault.exportJSON() {
            try? data.write(to: Self.vaultFileURL, options: .atomic)
        }
    }

    private func persistConfig() {
        if let data = try? JSONEncoder().encode(config) {
            defaults.set(data, forKey: Self.configDefaultsKey)
        }
    }
}
