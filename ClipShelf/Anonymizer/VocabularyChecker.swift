import AppKit
import Foundation
import NaturalLanguage

nonisolated final class VocabularyChecker: @unchecked Sendable {
    static let shared = VocabularyChecker()

    private let lock = NSLock()
    private var didProbeSpellChecker = false
    private var enSpellAvailable = false
    private var deSpellAvailable = false

    private lazy var englishDictWords: Set<String> = {
        let path = "/usr/share/dict/words"
        guard let content = try? String(contentsOfFile: path, encoding: .utf8) else {
            return []
        }
        var words = Set<String>()
        words.reserveCapacity(240_000)
        content.enumerateLines { line, _ in
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !trimmed.isEmpty {
                words.insert(trimmed)
            }
        }
        return words
    }()

    private let englishEmbedding: NLEmbedding? = NLEmbedding.wordEmbedding(for: .english)
    private let germanEmbedding: NLEmbedding? = NLEmbedding.wordEmbedding(for: .german)

    private static let camelCaseSafeTerms: Set<String> = [
        "GXP", "ETMF", "ECRF", "MRNA", "SAAS", "IOS", "MACOS", "IPADOS",
        "PHD", "IPAD", "IPHONE", "DEVOPS", "EMAIL", "E-MAIL"
    ]

    private static let commonDomainWords: Set<String> = [
        "pharma", "biotech", "medtech", "biopharma", "healthtech", "onboarding",
        "webinar", "outreach", "workflow", "workflows", "roadmap", "timeline",
        "timelines", "deliverable", "deliverables", "stakeholder", "stakeholders",
        "compliance", "pharmacovigilance", "preclinical", "biosimilar", "biosimilars",
        "dataset", "datasets", "dashboard", "dashboards", "kickoff", "spreadsheet",
        "spreadsheets", "benchmark", "benchmarks", "linkedin", "auditor", "auditors",
        "remediation", "biomarker", "biomarkers", "multicenter", "randomization",
        "unblinding", "lyophilization", "meeting", "quality", "clinical", "patient",
        "patients", "audit", "review", "batch", "sponsor", "sponsors", "validation",
        "contact", "contacts", "notes", "summary", "company", "companies", "vendor",
        "vendors", "client", "clients", "partner", "partners", "product", "products",
        "project", "projects", "trial", "trials", "study", "studies", "site", "sites",
        "role", "lead", "backup", "amount", "score", "status", "update", "report",
        "reports", "overview", "analysis", "results", "standards", "rules", "apply",
        "portal", "invoice", "consultant", "external", "internal", "confirmed",
        "next", "steps", "regarding", "follow", "duplicate", "demonstrate",
        "studie", "studien", "unternehmen", "validierung", "qualifizierung",
        "beratung", "prüfung", "herstellung", "entwicklung", "klinische",
        "klinischen", "klinischer", "qualität", "termin", "termine", "kunde",
        "kunden", "projekt", "projekte", "bericht", "berichte", "standort",
        "standorte", "protokoll", "protokolle", "wirkstoff", "wirkstoffe",
        "medikament", "medikamente", "präparat", "präparate", "abteilung",
        "abteilungen", "ergebnis", "ergebnisse", "übersicht", "zusammenfassung",
        "analyse", "dokument", "dokumente", "tabelle", "tabellen", "spalte",
        "spalten", "zeile", "zeilen", "notizen", "zusammenarbeit", "anbieter",
        "dienstleister", "firma", "firmen", "kontakt", "kontakte", "mitarbeiter",
        "leitung", "planung", "genehmigung", "freigabe", "abweichung", "änderung",
        "schulung", "inspektion", "überprüfung", "bewertung", "freigaben",
        "unterstützt", "wegen", "heute", "morgen", "gestern"
    ]

    private init() {}

    private func ensureProbed() {
        lock.lock()
        defer { lock.unlock() }
        guard !didProbeSpellChecker else { return }
        didProbeSpellChecker = true

        let enRange = NSSpellChecker.shared.checkSpelling(
            of: "zzzzxqwkj",
            startingAt: 0,
            language: "en",
            wrap: false,
            inSpellDocumentWithTag: 0,
            wordCount: nil
        )
        enSpellAvailable = (enRange.location != NSNotFound)

        let deRange = NSSpellChecker.shared.checkSpelling(
            of: "zzzzxqwkj",
            startingAt: 0,
            language: "de",
            wrap: false,
            inSpellDocumentWithTag: 0,
            wordCount: nil
        )
        deSpellAvailable = (deRange.location != NSNotFound)
    }

    var canCheckGerman: Bool {
        ensureProbed()
        return deSpellAvailable || germanEmbedding != nil
    }

    func isCamelCaseBrand(_ word: String) -> Bool {
        guard word.count >= 4,
              let first = word.first,
              first.isLetter else {
            return false
        }
        guard !Self.camelCaseSafeTerms.contains(word.uppercased()) else {
            return false
        }
        let tail = word.dropFirst()
        let hasLower = word.contains(where: \.isLowercase)
        let hasInternalUpper = tail.contains(where: \.isUppercase)
        return hasLower && hasInternalUpper
    }

    func isKnownWord(_ word: String, dominantLanguage: NLLanguage?) -> Bool {
        ensureProbed()
        let lower = word.lowercased()

        if Self.commonDomainWords.contains(lower) {
            return true
        }

        if enSpellAvailable {
            if NSSpellChecker.shared.checkSpelling(
                of: word, startingAt: 0, language: "en", wrap: false, inSpellDocumentWithTag: 0, wordCount: nil
            ).location == NSNotFound {
                return true
            }
            if NSSpellChecker.shared.checkSpelling(
                of: lower, startingAt: 0, language: "en", wrap: false, inSpellDocumentWithTag: 0, wordCount: nil
            ).location == NSNotFound {
                return true
            }
        }

        if deSpellAvailable {
            if NSSpellChecker.shared.checkSpelling(
                of: word, startingAt: 0, language: "de", wrap: false, inSpellDocumentWithTag: 0, wordCount: nil
            ).location == NSNotFound {
                return true
            }
            if NSSpellChecker.shared.checkSpelling(
                of: lower, startingAt: 0, language: "de", wrap: false, inSpellDocumentWithTag: 0, wordCount: nil
            ).location == NSNotFound {
                return true
            }
        }

        if englishDictWords.contains(lower) || hasKnownInflectedStem(lower) {
            return true
        }

        if englishEmbedding?.contains(lower) == true {
            return true
        }

        if germanEmbedding?.contains(lower) == true {
            return true
        }

        return false
    }

    private func hasKnownInflectedStem(_ lower: String) -> Bool {
        guard lower.count >= 5 else { return false }
        for suffix in ["ing", "es", "ed", "s"] where lower.hasSuffix(suffix) {
            let stem = String(lower.dropLast(suffix.count))
            if stem.count >= 3 && englishDictWords.contains(stem) {
                return true
            }
        }
        return false
    }
}
