import Foundation
import FoundationModels

nonisolated protocol LocalLLMProvider: Sendable {
    func detectEntities(
        in text: String,
        categories: Set<EntityCategory>,
        strictMode: Bool,
        preserveStandardAcronyms: Bool,
        columnHeader: String?,
        customInstructions: String
    ) async throws -> [DetectedSpan]
}

nonisolated enum AnonymizationPromptBuilder {
    static func systemPrompt(
        categories: Set<EntityCategory>,
        strictMode: Bool = false,
        preserveStandardAcronyms: Bool = true,
        customInstructions: String
    ) -> String {
        let sortedCategories = categories
            .sorted { $0.rawValue < $1.rawValue }
            .map(\.rawValue)
            .joined(separator: ", ")

        let categoryExamples: [(EntityCategory, String)] = [
            (.person, "PERSON: people's names and titles (Dr. Sarah Weber, Thomas Müller)"),
            (.organization, "ORG: ALL company, startup, vendor, consultancy, CRO, CDMO, sponsor, pharma, biotech, hospital, and brand names — including standalone or unfamiliar names WITHOUT legal suffixes like GmbH/AG/Inc (e.g. Activoris, Lonza, Veeva, Syntegon, Novartis Pharma AG)"),
            (.location, "LOCATION: cities, street addresses, sites, countries (Fabrikstrasse 2, 4056 Basel)"),
            (.properName, "NAME: proper nouns (Eigennamen) — clinical trial names & study titles (KEYNOTE-189, DESTINY-Breast04, Studie Aurora), drug/compound/product/brand names (Keytruda, BNT162b2, RO7123456), internal project codenames (Project Phoenix), and proprietary software/systems/sites"),
            (.abbreviation, "ABBR: proprietary abbreviations, company/sponsor/CRO/study acronyms, site codes, and person initials (NVS, AZ, GSK, BMS, J&J, S.W., M.K., Site DE-04)"),
            (.email, "EMAIL: email addresses"),
            (.phone, "PHONE: phone or fax numbers"),
            (.date, "DATE: specific calendar dates or birthdates"),
            (.identifier, "ID: trial registry IDs (NCT04829102, EudraCT 2024-001234-56), batch/lot/patient/employee IDs, IBANs"),
            (.url, "URL: web links and hostnames"),
            (.other, "OTHER: any other directly identifying proper noun or confidential term")
        ]

        let activeDescriptions = categoryExamples
            .filter { categories.contains($0.0) }
            .map { "- \($0.1)" }
            .joined(separator: "\n")

        var prompt = """
        You are a strict privacy and entity extraction engine for English, German, and multilingual text.
        Extract ONLY entities belonging to these enabled categories: \(sortedCategories).

        Enabled categories:
        \(activeDescriptions)

        Rules:
        1. Return ONLY exact verbatim substrings present in the input text. Never paraphrase, normalize, or invent text.
        2. Ignore existing bracketed placeholders such as [PERSON_1], [NAME_1], [ABBR_1], [EMAIL_1], [REDACTED].
        3. Always extract unfamiliar, invented, or standalone brand/company/product/trial names (e.g. Activoris, Lonza, Veeva) even as a single word with no legal suffix.
        4. Include indirect identifying phrases if they identify a specific person, organization, trial, or product.
        5. Return JSON: {"entities": [{"text": "...", "category": "..."}]} using the exact category codes above.
        6. If no entities apply, return {"entities": []}.
        """

        if preserveStandardAcronyms {
            prompt += "\n7. Keep generic regulatory/industry terms (GxP, GMP, GCP, FDA, EMA, ICH, ISO, SOP, CAPA, QMS, CRO, Phase I/II/III) unless they identify a specific company, trial, or product."
        }
        if strictMode {
            prompt += "\n8. STRICT MODE: Be thorough. Mask ALL proper nouns (Eigennamen), clinical trial/study names, drug/product/project names, and proprietary or ambiguous abbreviations/initials. When in doubt, include the entity."
        }

        let extra = customInstructions.trimmingCharacters(in: .whitespacesAndNewlines)
        if !extra.isEmpty {
            prompt += "\n\nAdditional user instructions:\n\(extra)"
        }
        return prompt
    }

    static func userPrompt(for text: String, columnHeader: String? = nil) -> String {
        var contextLine = ""
        if let header = columnHeader?.trimmingCharacters(in: .whitespacesAndNewlines),
           !header.isEmpty {
            contextLine = "Spreadsheet column header: \"\(header)\"\n"
        }
        return """
        Extract sensitive entities verbatim from the following text and return JSON {"entities": [{"text": "...", "category": "..."}]}.
        \(contextLine)Text:
        \(text)
        """
    }
}

// MARK: - Ollama Client

nonisolated struct OllamaClient: LocalLLMProvider {
    let baseURL: String
    let model: String

    init(baseURL: String, model: String) {
        self.baseURL = Self.normalizedBaseURL(baseURL)
        self.model = model.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func normalizedBaseURL(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "http://127.0.0.1:11434" }
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        return trimmed
    }

    private struct TagsResponse: Decodable {
        struct ModelInfo: Decodable { let name: String }
        let models: [ModelInfo]
    }

    static func listModels(baseURL: String) async throws -> [String] {
        let base = normalizedBaseURL(baseURL)
        guard let url = URL(string: "\(base)/api/tags") else {
            throw LocalAnonymizerError.ollamaConnectionFailed("Invalid URL: \(base)")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 5

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw LocalAnonymizerError.ollamaConnectionFailed(error.localizedDescription)
        }

        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw LocalAnonymizerError.ollamaHTTPError(http.statusCode, body)
        }

        let decoded = try JSONDecoder().decode(TagsResponse.self, from: data)
        return decoded.models.map(\.name)
    }

    private struct ChatRequest: Encodable {
        struct Message: Encodable { let role: String; let content: String }
        struct Options: Encodable { let temperature: Double }
        let model: String
        let messages: [Message]
        let stream: Bool
        let format: JSONValue
        let options: Options
    }

    private struct ChatResponse: Decodable {
        struct Message: Decodable { let content: String }
        let message: Message?
        let response: String?
    }

    private enum JSONValue: Encodable {
        case string(String)
        case object([String: JSONValue])
        case array([JSONValue])

        func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .string(let value): try container.encode(value)
            case .object(let dict): try container.encode(dict)
            case .array(let arr): try container.encode(arr)
            }
        }
    }

    private static let responseJSONSchema: JSONValue = .object([
        "type": .string("object"),
        "properties": .object([
            "entities": .object([
                "type": .string("array"),
                "items": .object([
                    "type": .string("object"),
                    "properties": .object([
                        "text": .object(["type": .string("string")]),
                        "category": .object(["type": .string("string")])
                    ]),
                    "required": .array([.string("text"), .string("category")])
                ])
            ])
        ]),
        "required": .array([.string("entities")])
    ])

    func detectEntities(
        in text: String,
        categories: Set<EntityCategory>,
        strictMode: Bool = false,
        preserveStandardAcronyms: Bool = true,
        columnHeader: String? = nil,
        customInstructions: String
    ) async throws -> [DetectedSpan] {
        guard !model.isEmpty else { throw LocalAnonymizerError.ollamaNotConfigured }
        guard let url = URL(string: "\(baseURL)/api/chat") else {
            throw LocalAnonymizerError.ollamaConnectionFailed("Invalid URL: \(baseURL)")
        }

        let systemPrompt = AnonymizationPromptBuilder.systemPrompt(
            categories: categories,
            strictMode: strictMode,
            preserveStandardAcronyms: preserveStandardAcronyms,
            customInstructions: customInstructions
        )
        let userPrompt = AnonymizationPromptBuilder.userPrompt(for: text, columnHeader: columnHeader)

        let payload = ChatRequest(
            model: model,
            messages: [
                .init(role: "system", content: systemPrompt),
                .init(role: "user", content: userPrompt)
            ],
            stream: false,
            format: Self.responseJSONSchema,
            options: .init(temperature: 0)
        )

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 120
        request.httpBody = try JSONEncoder().encode(payload)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw LocalAnonymizerError.ollamaConnectionFailed(error.localizedDescription)
        }

        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw LocalAnonymizerError.ollamaHTTPError(http.statusCode, body)
        }

        let decoded = try JSONDecoder().decode(ChatResponse.self, from: data)
        let content = decoded.message?.content ?? decoded.response ?? ""
        return Self.parseEntityJSON(content)
    }

    private struct RawEntity: Decodable {
        let text: String?
        let category: String?
    }

    private struct RawEntitiesWrapper: Decodable {
        let entities: [RawEntity]?
    }

    static func parseEntityJSON(_ content: String) -> [DetectedSpan] {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let candidates = extractJSONCandidates(from: trimmed)
        let decoder = JSONDecoder()

        for candidate in candidates {
            guard let data = candidate.data(using: .utf8) else { continue }
            if let wrapper = try? decoder.decode(RawEntitiesWrapper.self, from: data),
               let items = wrapper.entities {
                return convertRawEntities(items)
            }
            if let items = try? decoder.decode([RawEntity].self, from: data) {
                return convertRawEntities(items)
            }
        }
        return []
    }

    private static func convertRawEntities(_ items: [RawEntity]) -> [DetectedSpan] {
        items.compactMap { item in
            guard let rawText = item.text?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !rawText.isEmpty else { return nil }
            let category = EntityCategory.fromLLMString(item.category ?? "OTHER")
            return DetectedSpan(text: rawText, category: category, source: .llm)
        }
    }

    private static func extractJSONCandidates(from raw: String) -> [String] {
        var candidates: [String] = [raw]
        if raw.contains("```") {
            let lines = raw.components(separatedBy: .newlines)
            var insideFence = false
            var fencedLines: [String] = []
            for line in lines {
                let stripped = line.trimmingCharacters(in: .whitespaces)
                if stripped.hasPrefix("```") {
                    if insideFence { break } else { insideFence = true; continue }
                }
                if insideFence { fencedLines.append(line) }
            }
            let fenced = fencedLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !fenced.isEmpty { candidates.insert(fenced, at: 0) }
        }
        if let firstBrace = raw.firstIndex(of: "{"),
           let lastBrace = raw.lastIndex(of: "}"),
           firstBrace <= lastBrace {
            candidates.append(String(raw[firstBrace...lastBrace]))
        }
        if let firstBracket = raw.firstIndex(of: "["),
           let lastBracket = raw.lastIndex(of: "]"),
           firstBracket <= lastBracket {
            candidates.append(String(raw[firstBracket...lastBracket]))
        }
        return candidates
    }
}

// MARK: - Apple Intelligence Provider

@Generable
nonisolated struct FMExtractedEntity {
    @Guide(description: "Exact verbatim substring from the text")
    var text: String

    @Guide(description: "One of: PERSON, ORG, LOCATION, NAME, ABBR, EMAIL, PHONE, DATE, ID, URL, OTHER")
    var category: String
}

@Generable
nonisolated struct FMExtractedEntities {
    @Guide(description: "Sensitive entities found verbatim in the input text")
    var entities: [FMExtractedEntity]
}

nonisolated struct AppleIntelligenceProvider: LocalLLMProvider {
    init() {}

    static func availabilityStatus() -> (available: Bool, description: String) {
        switch SystemLanguageModel.default.availability {
        case .available:
            return (true, "Apple Intelligence On-Device Ready")
        case .unavailable(let reason):
            switch reason {
            case .deviceNotEligible:
                return (false, "This Mac is not eligible for Apple Intelligence")
            case .appleIntelligenceNotEnabled:
                return (false, "Apple Intelligence is turned off in System Settings")
            case .modelNotReady:
                return (false, "On-device model is downloading or preparing")
            @unknown default:
                return (false, "Apple Intelligence unavailable")
            }
        }
    }

    func detectEntities(
        in text: String,
        categories: Set<EntityCategory>,
        strictMode: Bool = false,
        preserveStandardAcronyms: Bool = true,
        columnHeader: String? = nil,
        customInstructions: String
    ) async throws -> [DetectedSpan] {
        let status = Self.availabilityStatus()
        guard status.available else {
            throw LocalAnonymizerError.appleIntelligenceUnavailable(status.description)
        }

        let model = SystemLanguageModel(
            useCase: .general,
            guardrails: .permissiveContentTransformations
        )
        let instructions = AnonymizationPromptBuilder.systemPrompt(
            categories: categories,
            strictMode: strictMode,
            preserveStandardAcronyms: preserveStandardAcronyms,
            customInstructions: customInstructions
        )
        let session = LanguageModelSession(model: model, instructions: instructions)
        let prompt = AnonymizationPromptBuilder.userPrompt(for: text, columnHeader: columnHeader)

        do {
            let response = try await session.respond(
                to: prompt,
                generating: FMExtractedEntities.self,
                options: GenerationOptions(sampling: .greedy)
            )
            return response.content.entities.compactMap { item in
                let trimmed = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return nil }
                return DetectedSpan(
                    text: trimmed,
                    category: EntityCategory.fromLLMString(item.category),
                    source: .llm
                )
            }
        } catch let error as LanguageModelSession.GenerationError {
            throw LocalAnonymizerError.appleIntelligenceFailed(describeGenerationError(error))
        } catch {
            throw LocalAnonymizerError.appleIntelligenceFailed(error.localizedDescription)
        }
    }

    private func describeGenerationError(_ error: LanguageModelSession.GenerationError) -> String {
        switch error {
        case .exceededContextWindowSize:
            return "Text chunk exceeded the on-device model context window."
        case .assetsUnavailable:
            return "On-device model assets are currently unavailable."
        case .guardrailViolation:
            return "Apple Intelligence safety guardrails blocked this text chunk."
        case .unsupportedLanguageOrLocale:
            return "Language or locale is not supported by Apple Intelligence."
        case .rateLimited:
            return "On-device model is temporarily rate-limited."
        case .concurrentRequests:
            return "Concurrent model requests are not allowed."
        case .refusal(_, let context):
            return "Model refused request: \(context.debugDescription)"
        default:
            return error.localizedDescription
        }
    }
}
