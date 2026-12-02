import Foundation

nonisolated enum MockValueGenerator {
    private static let personPool = [
        "Alex Morgan", "Jordan Keller", "Taylor Lind", "Samira Novak",
        "Robin Fischer", "Casey Brenner", "Jamie Brandt", "Morgan Vogt",
        "Riley Hartmann", "Avery Sommer", "Quinn Weber", "Devon Richter"
    ]

    private static let orgPool = [
        "Helios BioTech", "Aurelia Labs", "Veralis Pharma", "Nordic MedTech",
        "Caelum Sciences", "Kestrel Bio", "Solara Therapeutics", "Orbis Diagnostics",
        "Boreal Clinical", "Talisman Health", "Meridian Advisory", "Veritas Systems"
    ]

    private static let locationPool = [
        "Riverton", "Northbridge", "Lindenberg", "Alderstadt",
        "Clearwater", "Westfield", "Bergheim", "Oakridge",
        "Falkenburg", "Seebach", "Millbrook", "Steinbach"
    ]

    private static let properNamePool = [
        "Meridian", "Horizon", "Solstice", "Polaris", "Vesper",
        "Halcyon", "Lyra", "Zenith", "Calypso", "Aether"
    ]

    private static let hyphenStudyPrefixes = [
        "MERIDIAN", "HORIZON", "SOLSTICE", "POLARIS", "VESPER", "HALCYON"
    ]

    private static let initialsPool = [
        "A.M.", "J.K.", "T.L.", "S.N.", "R.F.", "C.B.", "J.B.", "M.V."
    ]

    private static let ampersandPool = [
        "H&B", "A&L", "V&P", "N&M", "C&S"
    ]

    private static let abbrevPool = [
        "HLB", "ARL", "VRL", "NMT", "CLM", "KST", "SLR", "ORB", "BRL", "TLM"
    ]

    private static let otherPool = [
        "Term-Alpha", "Term-Beta", "Term-Gamma", "Term-Delta", "Term-Epsilon", "Term-Zeta"
    ]

    static func generate(for original: String, category: EntityCategory, index: Int) -> String {
        let zeroIdx = max(0, index - 1)

        switch category {
        case .person:
            let base = zeroIdx < personPool.count ? personPool[zeroIdx] : "Person \(index)"
            let lower = original.lowercased()
            if lower.hasPrefix("prof. dr. ") {
                return "Prof. Dr. \(base)"
            } else if lower.hasPrefix("dr. ") {
                return "Dr. \(base)"
            } else if lower.hasPrefix("prof. ") {
                return "Prof. \(base)"
            }
            return base

        case .organization:
            return zeroIdx < orgPool.count ? orgPool[zeroIdx] : "SynthCorp \(index)"

        case .location:
            return zeroIdx < locationPool.count ? locationPool[zeroIdx] : "Location \(index)"

        case .properName:
            if original.contains("-") && original.contains(where: \.isNumber) {
                let prefix = hyphenStudyPrefixes[zeroIdx % hyphenStudyPrefixes.count]
                return "\(prefix)-\(100 + index)"
            }
            if !original.contains(" ") && original.filter(\.isNumber).count >= 3 {
                return "SYN\(100000 + index * 137)"
            }
            return zeroIdx < properNamePool.count ? properNamePool[zeroIdx] : "Project-\(index)"

        case .abbreviation:
            if original.contains(".") {
                return zeroIdx < initialsPool.count ? initialsPool[zeroIdx] : "X.\(index)."
            }
            if original.contains("&") {
                return zeroIdx < ampersandPool.count ? ampersandPool[zeroIdx] : "M&\(index)"
            }
            return zeroIdx < abbrevPool.count ? abbrevPool[zeroIdx] : "MK\(index)"

        case .email:
            return "contact\(index)@example.test"

        case .phone:
            return String(format: "+41 00 555 %04d", 100 + index)

        case .date:
            let month = ((index - 1) % 12) + 1
            let day = ((index * 5) % 27) + 1
            return String(format: "2025-%02d-%02d", month, day)

        case .identifier:
            let upper = original.uppercased()
            if upper.hasPrefix("NCT") {
                return String(format: "NCT0000%04d", 1000 + index)
            }
            if upper.contains("EUDRACT") {
                return String(format: "EudraCT 2025-%06d-10", 100 + index)
            }
            if upper.count >= 15,
               upper.prefix(2).allSatisfy(\.isLetter),
               upper.dropFirst(2).prefix(2).allSatisfy(\.isNumber) {
                return String(format: "XX00 0000 0000 0000 %04d", index)
            }
            return "ID-\(9000 + index)"

        case .url:
            return "https://portal-\(index).example.test"

        case .other:
            return zeroIdx < otherPool.count ? otherPool[zeroIdx] : "Term-\(index)"
        }
    }
}
