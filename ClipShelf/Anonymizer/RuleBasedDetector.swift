import Foundation
import NaturalLanguage

nonisolated struct RuleBasedDetector: Sendable {
    init() {}

    private struct RegexPattern {
        let pattern: String
        let category: EntityCategory
    }

    private static let basePatterns: [RegexPattern] = [
        RegexPattern(pattern: #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#, category: .email),
        RegexPattern(pattern: #"https?://[^\s<>"{}|\\^`\[\]]+"#, category: .url),
        RegexPattern(pattern: #"\bwww\.[^\s<>"{}|\\^`\[\]]+"#, category: .url),
        RegexPattern(pattern: #"\b[A-Z]{2}\d{2}(?:[ -]?[A-Z0-9]{4}){2,7}(?:[ -]?[A-Z0-9]{1,4})?\b"#, category: .identifier),
        RegexPattern(pattern: #"\b(?:(?:25[0-5]|2[0-4]\d|[01]?\d\d?)\.){3}(?:25[0-5]|2[0-4]\d|[01]?\d\d?)\b"#, category: .identifier),
        RegexPattern(pattern: #"(?i)\b(?:batch|lot|id|emp|pat|case|subj|prj|proj|po|inv|order)[-#:\s]+[A-Z0-9][A-Z0-9_-]{2,}\b"#, category: .identifier),
        RegexPattern(pattern: #"#\d{4,}\b"#, category: .identifier)
    ]

    private static let trialRegistryPatterns: [String] = [
        #"\bNCT\d{8}\b"#,
        #"(?i)\bEudraCT[\s:-]*\d{4}-\d{6}-\d{2}\b"#,
        #"(?i)\bEU[\s-]*CT[\s:-]*\d{4}-\d{6}-\d{2}\b"#,
        #"\bISRCTN\d{8}\b"#,
        #"\bDRKS\d{8}\b"#,
        #"\bACTRN\d{14}\b"#
    ]

    private static let hyphenatedProperCodePattern = #"\b[A-Z]{2,}[A-Z0-9]*-[A-Za-z0-9][A-Za-z0-9-]{1,}\b"#
    private static let alphanumericCompoundPattern = #"\b(?:[A-Z]{2,5}\d{3,}[A-Za-z0-9]*|[a-z]{1,2}[A-Z]{2,4}-\d{2,}[A-Za-z0-9]*)\b"#
    private static let contextCueProperNamePattern =
        #"(?i)\b(?:clinical\s+trial|klinische\s+studie|studie|study|trial|projekt|project|programm|program|protokoll|protocol|compound|wirkstoff|präparat|produkt|product|drug|medikament|system|plattform|platform|standort|site|zentrum)\b(?-i)(?:[:\s]+["“„']?([A-ZÄÖÜ][A-Za-zÄÖÜäöüß0-9_-]{2,}(?:\s+[A-ZÄÖÜ][A-Za-zÄÖÜäöüß0-9_-]{1,}){0,2})["”'']?)"#
    private static let legalSuffixOrgPattern =
        #"\b(?:[A-ZÄÖÜ][A-Za-zÄÖÜäöüß0-9&.-]+\s+){1,4}(?:GmbH|AG|SE|KG|OHG|UG|Inc\.?|Corp\.?|LLC|Ltd\.?|B\.V\.|N\.V\.|S\.A\.|S\.r\.l\.|S\.A\.R\.L\.|A/S|ApS|PLC|Co\.\s*KG)\b"#
    private static let dottedInitialsPattern =
        #"(?<![A-Za-zÄÖÜäöüß0-9])[A-ZÄÖÜ]\.\s?[A-ZÄÖÜ]\.(?:\s?[A-ZÄÖÜ]\.)?(?![A-Za-zÄÖÜäöüß0-9])"#
    private static let ampersandAcronymPattern =
        #"(?<![A-Za-z0-9])[A-Z]{1,3}&[A-Z]{1,3}(?![A-Za-z0-9])"#
    private static let uppercaseAbbrevPattern = #"\b[A-ZÄÖÜ]{2,6}\b"#
    private static let alphaWordPattern = #"\b[A-Za-zÄÖÜäöüß]{2,}\b"#
    private static let mixedCaseCandidatePattern = #"\b[A-Za-zÄÖÜ][A-Za-zÄÖÜäöüß]{2,24}\b"#

    private static let orgPartnerCueWords: Set<String> = [
        "with", "at", "from", "for", "by", "client", "customer", "vendor", "supplier",
        "partner", "sponsor", "company", "cro", "cdmo", "consultancy",
        "mit", "bei", "von", "für", "kunde", "firma", "unternehmen", "beratung",
        "anbieter", "dienstleister"
    ]

    private static let germanAbstractSuffixes: [String] = [
        "ung", "keit", "heit", "schaft", "ierung", "tät", "ismus", "wesen",
        "leitung", "prüfung", "planung", "bericht"
    ]

    private static let trivialDateWords: Set<String> = [
        "today", "tomorrow", "yesterday", "now", "heute", "morgen", "gestern", "jetzt"
    ]

    private static let commonDottedAbbreviations: Set<String> = [
        "z.b.", "d.h.", "u.a.", "o.ä.", "e.g.", "i.e.", "i.d.r.", "u.s.w.", "v.a.", "s.o.", "s.u.",
        "b.v.", "n.v.", "s.a."
    ]

    private static let contextCueStopWords: Set<String> = [
        "phase", "part", "teil", "arm", "group", "gruppe", "version", "status", "update",
        "report", "bericht", "team", "manager", "lead", "audit", "review", "data", "daten",
        "plan", "design", "result", "results", "ergebnisse", "overview", "summary", "analysis",
        "analyse", "start", "end", "ende", "protocol", "protokoll", "number", "code", "name",
        "title", "titel", "id", "ii", "iii", "iv"
    ]

    static let safeHyphenatedTokens: Set<String> = [
        "COVID-19", "EU-GMP", "US-FDA", "E-MAIL", "C-LEVEL", "B2B", "B2C",
        "ISO-9001", "ISO-13485", "GAMP-5", "PHASE-I", "PHASE-II", "PHASE-III", "PHASE-IV"
    ]

    static let standardSafeAcronyms: Set<String> = [
        "GXP", "GMP", "GCP", "GLP", "GDP", "GAMP", "FDA", "EMA", "ICH", "ISO",
        "SOP", "CAPA", "QMS", "CSV", "CSA", "QA", "QC", "CRO", "CDMO", "CMO",
        "IMP", "IND", "NDA", "BLA", "MAA", "CTIS", "EDC", "CTMS", "ETMF", "LIMS",
        "ERP", "CRM", "CFR", "ANNEX", "WHO", "NIH", "BFARM", "PEI", "MHRA", "PMDA",
        "SAE", "AE", "ICF", "IRB", "IEC", "DSMB", "CRF", "ECRF", "SDV", "TMF",
        "CSR", "SAP", "PK", "PD", "BMI", "ECG", "MRI", "CT", "DNA", "RNA", "MRNA",
        "PCR", "API", "DP", "DS", "CMC", "PQ", "OQ", "IQ", "DQ", "URS", "FS",
        "FMEA", "RCA", "OOS", "OOT", "DEV", "CC", "MBR", "EBR", "MES", "SCADA", "PLC",
        "AI", "ML", "LLM", "NLP", "IT", "HR", "PR", "R&D", "KPI", "ROI", "OKR",
        "FAQ", "TBD", "TBA", "ETA", "ASAP", "FYI", "RFP", "RFQ", "SOW", "SLA",
        "B2B", "B2C", "SAAS", "PDF", "XLSX", "DOCX", "PPTX", "JSON", "XML", "HTML",
        "HTTP", "HTTPS", "URL", "URI", "SQL", "GDPR", "DSGVO", "HIPAA",
        "EU", "US", "USA", "UK", "CH", "DE", "AT", "FR", "NL", "BE", "ES",
        "SE", "DK", "NO", "FI", "PL", "JP", "CN", "DACH", "EMEA", "APAC", "LATAM", "NA",
        "USD", "EUR", "CHF", "GBP",
        "CEO", "CFO", "CTO", "COO", "CIO", "CSO", "VP", "SVP", "EVP",
        "MD", "PHD", "DR", "MR", "MS", "MRS",
        "GMBH", "AG", "KG", "OHG", "UG", "INC", "LTD", "LLC", "CORP", "NV", "BV", "SA", "SRL", "SARL",
        "YOY", "QOQ", "MOM", "FY", "Q1", "Q2", "Q3", "Q4",
        "AM", "PM", "CET", "CEST", "UTC", "GMT", "EST", "PST",
        "JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC",
        "MON", "TUE", "WED", "THU", "FRI", "SAT", "SUN",
        "OK", "ID", "VS", "ETC", "EG", "IE", "OR", "AND", "THE", "FOR", "NOT", "ALL",
        "NEW", "OLD", "MAX", "MIN", "AVG", "SUM", "REF", "EXT", "TEL", "FAX", "MOB", "YES",
        "IN", "ON", "TO", "OF", "IS", "BY", "AS", "AN", "BE", "DO", "IF", "MY", "WE",
        "HE", "UP", "SO", "GO", "IM", "ZU", "AB", "AUF", "AUS", "BEI", "BIS", "DER",
        "DIE", "DAS", "UND", "MIT", "VON", "FÜR", "EIN", "IST", "WIR", "SIE", "IHR",
        "ALS", "NUR", "II", "III", "IV", "VI", "VII", "VIII", "IX", "XI", "XII",
        "COVID", "PHASE", "PART", "ARM", "NOTE", "NOTES"
    ]

    func detect(
        in text: String,
        config: AnonymizationConfig,
        includeNLTagger: Bool,
        protectedTokens: Set<String> = []
    ) -> [DetectedSpan] {
        guard !text.isEmpty else { return [] }

        let neverRedact = config.normalizedNeverRedactSet
        let protectedLower = Set(protectedTokens.map { $0.lowercased() })
        var results: [DetectedSpan] = []
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)

        func accept(_ value: String, isCustom: Bool = false) -> Bool {
            shouldAccept(value, isCustom: isCustom, neverRedact: neverRedact, protectedLower: protectedLower)
        }

        // 1. Base patterns
        for item in Self.basePatterns where config.enabledCategories.contains(item.category) {
            guard let regex = try? NSRegularExpression(pattern: item.pattern, options: []) else { continue }
            for match in regex.matches(in: text, options: [], range: nsRange) {
                guard let range = Range(match.range, in: text) else { continue }
                var value = String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
                if item.category == .url {
                    value = trimTrailingURLPunctuation(value)
                }
                if accept(value) {
                    results.append(DetectedSpan(text: value, category: item.category, source: .rules))
                }
            }
        }

        // 2. Trial registry IDs
        if config.enabledCategories.contains(.identifier) || config.enabledCategories.contains(.properName) {
            let registryCategory: EntityCategory = config.enabledCategories.contains(.identifier) ? .identifier : .properName
            for pattern in Self.trialRegistryPatterns {
                guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { continue }
                for match in regex.matches(in: text, options: [], range: nsRange) {
                    guard let range = Range(match.range, in: text) else { continue }
                    let value = String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if accept(value) {
                        results.append(DetectedSpan(text: value, category: registryCategory, source: .rules))
                    }
                }
            }
        }

        // 3. Eigennamen: hyphenated study codes, alphanumeric compound codes, context-cued names
        if config.enabledCategories.contains(.properName) {
            if let regex = try? NSRegularExpression(pattern: Self.hyphenatedProperCodePattern, options: []) {
                for match in regex.matches(in: text, options: [], range: nsRange) {
                    guard let range = Range(match.range, in: text) else { continue }
                    let value = String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if config.preserveStandardAcronyms && Self.safeHyphenatedTokens.contains(value.uppercased()) {
                        continue
                    }
                    if accept(value) {
                        results.append(DetectedSpan(text: value, category: .properName, source: .rules))
                    }
                }
            }

            if let regex = try? NSRegularExpression(pattern: Self.alphanumericCompoundPattern, options: []) {
                for match in regex.matches(in: text, options: [], range: nsRange) {
                    guard let range = Range(match.range, in: text) else { continue }
                    let value = String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if accept(value) {
                        results.append(DetectedSpan(text: value, category: .properName, source: .rules))
                    }
                }
            }

            if let regex = try? NSRegularExpression(pattern: Self.contextCueProperNamePattern, options: []) {
                for match in regex.matches(in: text, options: [], range: nsRange) {
                    guard match.numberOfRanges >= 2,
                          let range = Range(match.range(at: 1), in: text) else { continue }
                    let value = String(text[range])
                        .trimmingCharacters(in: CharacterSet(charactersIn: "\"“”„'").union(.whitespacesAndNewlines))
                    let lower = value.lowercased()
                    let firstToken = lower.split(separator: " ").first.map(String.init) ?? lower
                    if Self.contextCueStopWords.contains(lower) || Self.contextCueStopWords.contains(firstToken) {
                        continue
                    }
                    if config.preserveStandardAcronyms && Self.standardSafeAcronyms.contains(value.uppercased()) {
                        continue
                    }
                    if accept(value) {
                        results.append(DetectedSpan(text: value, category: .properName, source: .rules))
                    }
                }
            }
        }

        // 4. Legal-suffix organization names
        if config.enabledCategories.contains(.organization),
           let orgRegex = try? NSRegularExpression(pattern: Self.legalSuffixOrgPattern, options: []) {
            for match in orgRegex.matches(in: text, options: [], range: nsRange) {
                guard let range = Range(match.range, in: text) else { continue }
                let value = String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
                if accept(value) {
                    results.append(DetectedSpan(text: value, category: .organization, source: .rules))
                }
            }
        }

        // 5. Abbreviations & initials
        if config.enabledCategories.contains(.abbreviation) {
            if let dottedRegex = try? NSRegularExpression(pattern: Self.dottedInitialsPattern, options: []) {
                for match in dottedRegex.matches(in: text, options: [], range: nsRange) {
                    guard let range = Range(match.range, in: text) else { continue }
                    let value = String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
                    let compactLower = value.lowercased().replacingOccurrences(of: " ", with: "")
                    if Self.commonDottedAbbreviations.contains(compactLower) { continue }
                    if accept(value) {
                        results.append(DetectedSpan(text: value, category: .abbreviation, source: .rules))
                    }
                }
            }

            if let ampRegex = try? NSRegularExpression(pattern: Self.ampersandAcronymPattern, options: []) {
                for match in ampRegex.matches(in: text, options: [], range: nsRange) {
                    guard let range = Range(match.range, in: text) else { continue }
                    let value = String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if config.preserveStandardAcronyms && Self.standardSafeAcronyms.contains(value.uppercased()) {
                        continue
                    }
                    if accept(value) {
                        results.append(DetectedSpan(text: value, category: .abbreviation, source: .rules))
                    }
                }
            }

            if let abbrevRegex = try? NSRegularExpression(pattern: Self.uppercaseAbbrevPattern, options: []),
               let alphaRegex = try? NSRegularExpression(pattern: Self.alphaWordPattern, options: []) {
                for line in text.components(separatedBy: .newlines) {
                    guard !line.isEmpty else { continue }
                    let lineRange = NSRange(line.startIndex..<line.endIndex, in: line)

                    let alphaMatches = alphaRegex.matches(in: line, options: [], range: lineRange)
                    if alphaMatches.count >= 2 {
                        var allCapsCount = 0
                        for m in alphaMatches {
                            if let r = Range(m.range, in: line) {
                                let w = String(line[r])
                                if w == w.uppercased() && w != w.lowercased() {
                                    allCapsCount += 1
                                }
                            }
                        }
                        if Double(allCapsCount) / Double(alphaMatches.count) > 0.6 {
                            continue
                        }
                    }

                    for match in abbrevRegex.matches(in: line, options: [], range: lineRange) {
                        guard let range = Range(match.range, in: line) else { continue }
                        let value = String(line[range]).trimmingCharacters(in: .whitespacesAndNewlines)
                        if value.count == 2 && !config.strictMode { continue }
                        if config.preserveStandardAcronyms && Self.standardSafeAcronyms.contains(value.uppercased()) {
                            continue
                        }
                        if accept(value) {
                            results.append(DetectedSpan(text: value, category: .abbreviation, source: .rules))
                        }
                    }
                }
            }
        }

        // 5b. OOV capitalized brand / company / proper-noun detection
        if (config.enabledCategories.contains(.organization) || config.enabledCategories.contains(.properName)),
           let candidateRegex = try? NSRegularExpression(pattern: Self.mixedCaseCandidatePattern, options: []) {
            let dominantLanguage = NLLanguageRecognizer.dominantLanguage(for: text)
            let alphaWordCount: Int = {
                guard let alphaRegex = try? NSRegularExpression(pattern: Self.alphaWordPattern, options: []) else {
                    return 0
                }
                return alphaRegex.numberOfMatches(in: text, options: [], range: nsRange)
            }()
            let isShortCell = alphaWordCount <= 4
            let checker = VocabularyChecker.shared

            for match in candidateRegex.matches(in: text, options: [], range: nsRange) {
                guard let range = Range(match.range, in: text) else { continue }
                let word = String(text[range])

                if word == word.uppercased() { continue }
                if config.preserveStandardAcronyms && Self.standardSafeAcronyms.contains(word.uppercased()) {
                    continue
                }
                if !accept(word) { continue }

                if range.lowerBound > text.startIndex {
                    let prevChar = text[text.index(before: range.lowerBound)]
                    if prevChar == "@" || prevChar == "/" { continue }
                }

                if checker.isCamelCaseBrand(word) {
                    let cat: EntityCategory = config.enabledCategories.contains(.organization) ? .organization : .properName
                    results.append(DetectedSpan(text: word, category: cat, source: .rules))
                    continue
                }

                guard word.count >= 4,
                      let first = word.first,
                      first.isUppercase,
                      word.contains(where: \.isLowercase) else {
                    continue
                }

                if !checker.isKnownWord(word, dominantLanguage: dominantLanguage) {
                    let prevWord = precedingWord(in: text, before: range.lowerBound)?.lowercased()
                    let isOrgCued = prevWord.map { Self.orgPartnerCueWords.contains($0) } ?? false
                    let lower = word.lowercased()
                    let hasGermanAbstractSuffix = !config.strictMode
                        && Self.germanAbstractSuffixes.contains { lower.hasSuffix($0) }

                    let shouldAcceptOOV = isOrgCued
                        || isShortCell
                        || config.strictMode
                        || ((dominantLanguage != .german || checker.canCheckGerman) && !hasGermanAbstractSuffix)

                    if shouldAcceptOOV {
                        let preferOrg = isOrgCued || isShortCell
                        let cat: EntityCategory
                        if preferOrg {
                            cat = config.enabledCategories.contains(.organization) ? .organization : .properName
                        } else {
                            cat = config.enabledCategories.contains(.properName) ? .properName : .organization
                        }
                        results.append(DetectedSpan(text: word, category: cat, source: .rules))
                    }
                }
            }
        }

        // 6. NSDataDetector for phones and dates
        var checkingTypes: NSTextCheckingResult.CheckingType = []
        if config.enabledCategories.contains(.phone) { checkingTypes.insert(.phoneNumber) }
        if config.enabledCategories.contains(.date) { checkingTypes.insert(.date) }
        if !checkingTypes.isEmpty,
           let detector = try? NSDataDetector(types: checkingTypes.rawValue) {
            for match in detector.matches(in: text, options: [], range: nsRange) {
                guard let range = Range(match.range, in: text) else { continue }
                let value = String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
                switch match.resultType {
                case .phoneNumber:
                    if value.filter(\.isNumber).count >= 6, accept(value) {
                        results.append(DetectedSpan(text: value, category: .phone, source: .rules))
                    }
                case .date:
                    let lower = value.lowercased()
                    if !Self.trivialDateWords.contains(lower), value.contains(where: \.isNumber), accept(value) {
                        results.append(DetectedSpan(text: value, category: .date, source: .rules))
                    }
                default:
                    break
                }
            }
        }

        // 7. Optional Apple NLTagger NER
        if includeNLTagger {
            let tagger = NLTagger(tagSchemes: [.nameType])
            tagger.string = text
            let options: NLTagger.Options = [.omitPunctuation, .omitWhitespace, .joinNames]
            tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType, options: options) { tag, tokenRange in
                guard let tag else { return true }
                let mappedCategory: EntityCategory?
                switch tag {
                case .personalName: mappedCategory = .person
                case .organizationName: mappedCategory = .organization
                case .placeName: mappedCategory = .location
                default: mappedCategory = nil
                }
                if let category = mappedCategory, config.enabledCategories.contains(category) {
                    let value = String(text[tokenRange]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !(config.preserveStandardAcronyms && Self.standardSafeAcronyms.contains(value.uppercased())),
                       accept(value) {
                        results.append(DetectedSpan(text: value, category: category, source: .nlTagger))
                    }
                }
                return true
            }
        }

        // 8. Custom always-redact terms
        for term in config.alwaysRedactTerms {
            let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if text.range(of: trimmed, options: .caseInsensitive) != nil, accept(trimmed, isCustom: true) {
                results.append(DetectedSpan(text: trimmed, category: .other, source: .customRule))
            }
        }

        return results
    }

    private func precedingWord(in text: String, before index: String.Index) -> String? {
        var cursor = index
        let skipChars = CharacterSet.whitespacesAndNewlines
            .union(CharacterSet(charactersIn: ":;,-–—(\"'„“"))
        while cursor > text.startIndex {
            let prev = text.index(before: cursor)
            if text[prev].unicodeScalars.allSatisfy({ skipChars.contains($0) }) {
                cursor = prev
            } else {
                break
            }
        }
        let end = cursor
        while cursor > text.startIndex {
            let prev = text.index(before: cursor)
            if text[prev].isLetter || text[prev].isNumber {
                cursor = prev
            } else {
                break
            }
        }
        guard cursor < end else { return nil }
        return String(text[cursor..<end])
    }

    private func trimTrailingURLPunctuation(_ url: String) -> String {
        var result = url
        let trailingChars = CharacterSet(charactersIn: ".,;:!?)\"'")
        while let last = result.unicodeScalars.last, trailingChars.contains(last) {
            if last == ")" {
                let openCount = result.filter { $0 == "(" }.count
                let closeCount = result.filter { $0 == ")" }.count
                if openCount >= closeCount { break }
            }
            result.removeLast()
        }
        return result
    }

    private func shouldAccept(
        _ value: String,
        isCustom: Bool,
        neverRedact: Set<String>,
        protectedLower: Set<String>
    ) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if !isCustom && trimmed.count < 2 { return false }
        if SpanReplacer.isPlaceholderToken(trimmed) { return false }
        let lower = trimmed.lowercased()
        if neverRedact.contains(lower) { return false }
        if protectedLower.contains(lower) { return false }
        return true
    }
}
