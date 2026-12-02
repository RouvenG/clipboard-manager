import Foundation

nonisolated enum EntityCategory: String, CaseIterable, Identifiable, Codable, Sendable {
    case person = "PERSON"
    case organization = "ORG"
    case location = "LOCATION"
    case properName = "NAME"
    case abbreviation = "ABBR"
    case email = "EMAIL"
    case phone = "PHONE"
    case date = "DATE"
    case identifier = "ID"
    case url = "URL"
    case other = "OTHER"

    var id: String { rawValue }
    var tagPrefix: String { rawValue }

    var displayName: String {
        switch self {
        case .person: "Person"
        case .organization: "Org"
        case .location: "Location"
        case .properName: "Proper Names"
        case .abbreviation: "Abbrev."
        case .email: "Email"
        case .phone: "Phone"
        case .date: "Date"
        case .identifier: "ID"
        case .url: "URL"
        case .other: "Other"
        }
    }

    var symbolName: String {
        switch self {
        case .person: "person.fill"
        case .organization: "building.2.fill"
        case .location: "mappin.and.ellipse"
        case .properName: "textformat.abc"
        case .abbreviation: "character.textbox"
        case .email: "envelope.fill"
        case .phone: "phone.fill"
        case .date: "calendar"
        case .identifier: "number.square.fill"
        case .url: "link"
        case .other: "tag.fill"
        }
    }

    var shortHint: String {
        switch self {
        case .person: "People & titles"
        case .organization: "Companies, sponsors, CROs"
        case .location: "Cities, addresses, sites"
        case .properName: "Trials, drugs, projects"
        case .abbreviation: "NVS, J&J, S.W."
        case .email: "Email addresses"
        case .phone: "Phone & fax numbers"
        case .date: "Calendar dates"
        case .identifier: "NCT, EudraCT, Batch, IBAN"
        case .url: "Links & domains"
        case .other: "Custom terms"
        }
    }

    static func fromLLMString(_ raw: String) -> EntityCategory {
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        switch normalized {
        case "PERSON", "PER", "PEOPLE", "INDIVIDUAL":
            return .person
        case "ORG", "ORGANIZATION", "ORGANISATION", "COMPANY", "VENDOR", "CLIENT":
            return .organization
        case "LOCATION", "LOC", "ADDRESS", "CITY", "COUNTRY", "PLACE", "GPE":
            return .location
        case "NAME", "PROPER_NAME", "PROPERNAME", "EIGENNAME", "TRIAL", "CLINICAL_TRIAL",
             "STUDY", "DRUG", "COMPOUND", "PRODUCT", "BRAND", "PROJECT", "CODENAME",
             "SYSTEM", "SOFTWARE", "TOOL":
            return .properName
        case "ABBR", "ABBREV", "ABBREVIATION", "ACRONYM", "INITIALS", "SHORT_NAME", "CODE":
            return .abbreviation
        case "EMAIL", "E-MAIL", "MAIL":
            return .email
        case "PHONE", "TEL", "TELEPHONE", "MOBILE", "FAX":
            return .phone
        case "DATE", "DOB", "TIME", "DATETIME":
            return .date
        case "ID", "IDENTIFIER", "BATCH", "LOT", "IBAN", "SSN", "PASSPORT", "LICENSE", "ACCOUNT", "NUMBER":
            return .identifier
        case "URL", "URI", "WEBSITE", "DOMAIN", "LINK":
            return .url
        default:
            return EntityCategory(rawValue: normalized) ?? .other
        }
    }
}

nonisolated enum ReplacementStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case consistentPlaceholders
    case mockValues
    case categoryTags
    case redacted

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .consistentPlaceholders: "[TAG_1]"
        case .mockValues: "Mock"
        case .categoryTags: "[TAG]"
        case .redacted: "[REDACTED]"
        }
    }

    var detailLabel: String {
        switch self {
        case .consistentPlaceholders: "Consistent ([PERSON_1], reversible)"
        case .mockValues: "Mock Values (realistic fake names, reversible)"
        case .categoryTags: "Category Tags ([PERSON])"
        case .redacted: "Uniform ([REDACTED])"
        }
    }

    var isReversible: Bool {
        self == .consistentPlaceholders || self == .mockValues
    }
}

nonisolated enum EngineBackend: String, CaseIterable, Identifiable, Codable, Sendable {
    case ollama
    case appleIntelligence
    case rulesOnly

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .ollama: "Ollama (Local LLM)"
        case .appleIntelligence: "Apple Intelligence (On-Device)"
        case .rulesOnly: "Fast Rules + Apple NER"
        }
    }
}

nonisolated enum DetectionSource: String, Codable, Sendable {
    case rules
    case nlTagger
    case llm
    case customRule
}

nonisolated struct DetectedSpan: Hashable, Sendable {
    let text: String
    let category: EntityCategory
    let source: DetectionSource

    init(text: String, category: EntityCategory, source: DetectionSource) {
        self.text = text
        self.category = category
        self.source = source
    }
}

nonisolated struct VaultEntry: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    let style: ReplacementStyle
    let placeholder: String
    let original: String
    let category: EntityCategory
    var occurrences: Int

    init(
        id: UUID = UUID(),
        style: ReplacementStyle = .consistentPlaceholders,
        placeholder: String,
        original: String,
        category: EntityCategory,
        occurrences: Int = 1
    ) {
        self.id = id
        self.style = style
        self.placeholder = placeholder
        self.original = original
        self.category = category
        self.occurrences = occurrences
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.style = try container.decodeIfPresent(ReplacementStyle.self, forKey: .style) ?? .consistentPlaceholders
        self.placeholder = try container.decode(String.self, forKey: .placeholder)
        self.original = try container.decode(String.self, forKey: .original)
        self.category = try container.decode(EntityCategory.self, forKey: .category)
        self.occurrences = try container.decodeIfPresent(Int.self, forKey: .occurrences) ?? 1
    }
}

nonisolated struct AnonymizationConfig: Codable, Equatable, Sendable {
    var backend: EngineBackend
    var ollamaBaseURL: String
    var ollamaModel: String
    var useRulePrePass: Bool
    var useNLTaggerInPrePass: Bool
    var enabledCategories: Set<EntityCategory>
    var replacementStyle: ReplacementStyle
    var strictMode: Bool
    var preserveStandardAcronyms: Bool
    var reviewBeforePaste: Bool
    var alwaysRedactTerms: [String]
    var neverRedactTerms: [String]
    var customInstructions: String

    init(
        backend: EngineBackend = .rulesOnly,
        ollamaBaseURL: String = "http://127.0.0.1:11434",
        ollamaModel: String = "",
        useRulePrePass: Bool = true,
        useNLTaggerInPrePass: Bool = false,
        enabledCategories: Set<EntityCategory> = Set(EntityCategory.allCases),
        replacementStyle: ReplacementStyle = .consistentPlaceholders,
        strictMode: Bool = false,
        preserveStandardAcronyms: Bool = true,
        reviewBeforePaste: Bool = true,
        alwaysRedactTerms: [String] = [],
        neverRedactTerms: [String] = [],
        customInstructions: String = ""
    ) {
        self.backend = backend
        self.ollamaBaseURL = ollamaBaseURL
        self.ollamaModel = ollamaModel
        self.useRulePrePass = useRulePrePass
        self.useNLTaggerInPrePass = useNLTaggerInPrePass
        self.enabledCategories = enabledCategories
        self.replacementStyle = replacementStyle
        self.strictMode = strictMode
        self.preserveStandardAcronyms = preserveStandardAcronyms
        self.reviewBeforePaste = reviewBeforePaste
        self.alwaysRedactTerms = alwaysRedactTerms
        self.neverRedactTerms = neverRedactTerms
        self.customInstructions = customInstructions
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.backend = try container.decodeIfPresent(EngineBackend.self, forKey: .backend) ?? .rulesOnly
        self.ollamaBaseURL = try container.decodeIfPresent(String.self, forKey: .ollamaBaseURL) ?? "http://127.0.0.1:11434"
        self.ollamaModel = try container.decodeIfPresent(String.self, forKey: .ollamaModel) ?? ""
        self.useRulePrePass = try container.decodeIfPresent(Bool.self, forKey: .useRulePrePass) ?? true
        self.useNLTaggerInPrePass = try container.decodeIfPresent(Bool.self, forKey: .useNLTaggerInPrePass) ?? false
        self.enabledCategories = try container.decodeIfPresent(Set<EntityCategory>.self, forKey: .enabledCategories) ?? Set(EntityCategory.allCases)
        self.replacementStyle = try container.decodeIfPresent(ReplacementStyle.self, forKey: .replacementStyle) ?? .consistentPlaceholders
        self.strictMode = try container.decodeIfPresent(Bool.self, forKey: .strictMode) ?? false
        self.preserveStandardAcronyms = try container.decodeIfPresent(Bool.self, forKey: .preserveStandardAcronyms) ?? true
        self.reviewBeforePaste = try container.decodeIfPresent(Bool.self, forKey: .reviewBeforePaste) ?? true
        self.alwaysRedactTerms = try container.decodeIfPresent([String].self, forKey: .alwaysRedactTerms) ?? []
        self.neverRedactTerms = try container.decodeIfPresent([String].self, forKey: .neverRedactTerms) ?? []
        self.customInstructions = try container.decodeIfPresent(String.self, forKey: .customInstructions) ?? ""
    }

    var normalizedNeverRedactSet: Set<String> {
        Set(
            neverRedactTerms
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { !$0.isEmpty }
        )
    }
}

nonisolated struct AnonymizationResult: Sendable {
    let output: String
    let replacementsCount: Int
    let detectedSpans: [DetectedSpan]
}

nonisolated enum LocalAnonymizerError: LocalizedError, Sendable {
    case ollamaNotConfigured
    case ollamaConnectionFailed(String)
    case ollamaHTTPError(Int, String)
    case appleIntelligenceUnavailable(String)
    case appleIntelligenceFailed(String)
    case invalidVaultData(String)

    var errorDescription: String? {
        switch self {
        case .ollamaNotConfigured:
            "No Ollama model is selected. Pick a model in Settings → Anonymizer or switch to Apple Intelligence / Fast Rules."
        case .ollamaConnectionFailed(let detail):
            "Cannot connect to Ollama (\(detail)). Make sure `ollama serve` is running or switch backends."
        case .ollamaHTTPError(let code, let body):
            "Ollama returned HTTP \(code): \(body)"
        case .appleIntelligenceUnavailable(let reason):
            "Apple Intelligence is unavailable: \(reason)"
        case .appleIntelligenceFailed(let detail):
            "Apple Intelligence failed: \(detail)"
        case .invalidVaultData(let detail):
            "Invalid vault JSON: \(detail)"
        }
    }
}
