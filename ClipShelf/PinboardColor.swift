import AppKit
import SwiftUI

/// The colors a pinboard can have. Stored by raw value, so only append new cases.
enum PinboardColor: Int, CaseIterable, Identifiable {
    case blue, orange, green, pink, purple, teal, yellow, red, indigo, brown

    var id: Int { rawValue }

    var name: String { "\(self)".capitalized }

    var color: Color { Color(nsColor: nsColor) }

    var nsColor: NSColor {
        switch self {
        case .blue: .systemBlue
        case .orange: .systemOrange
        case .green: .systemGreen
        case .pink: .systemPink
        case .purple: .systemPurple
        case .teal: .systemTeal
        case .yellow: .systemYellow
        case .red: .systemRed
        case .indigo: .systemIndigo
        case .brown: .systemBrown
        }
    }

    /// A filled circle for menus, which would otherwise draw SwiftUI images in a single tint.
    var swatch: NSImage {
        let image = NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
            nsColor.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
            return true
        }
        image.isTemplate = false
        return image
    }

    /// The first color in palette order that the fewest boards use, so new boards stay distinguishable.
    static func leastUsed(by boards: [Pinboard]) -> PinboardColor {
        let used = boards.map(\.color)
        return allCases.min { a, b in used.count { $0 == a } < used.count { $0 == b } } ?? .blue
    }
}

extension Pinboard {
    var color: PinboardColor {
        let count = PinboardColor.allCases.count
        let index = colorIndex ?? sortIndex
        return PinboardColor.allCases[(index % count + count) % count]
    }
}

/// A badge per pinboard a clip is in (color dot and name), in tab order. Shows as many as fit, then "+N".
struct PinboardBadges: View {
    let boards: [Pinboard]

    var body: some View {
        let sorted = boards.sorted { $0.sortIndex < $1.sortIndex }
        if !sorted.isEmpty {
            ViewThatFits(in: .horizontal) {
                ForEach((1...sorted.count).reversed(), id: \.self) { shown in
                    HStack(spacing: 4) {
                        ForEach(sorted.prefix(shown)) { badge($0) }
                        if shown < sorted.count {
                            Text("+\(sorted.count - shown)").font(.caption2.weight(.medium)).foregroundStyle(.secondary)
                        }
                    }
                    .fixedSize()
                }
            }
            .help("In " + sorted.map(\.name).joined(separator: ", "))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("In " + sorted.map(\.name).joined(separator: ", "))
        }
    }

    private func badge(_ board: Pinboard) -> some View {
        HStack(spacing: 4) {
            Circle().fill(board.color.color).frame(width: 7, height: 7)
            Text(board.name.count > 24 ? board.name.prefix(23) + "…" : board.name)
                .font(.caption2.weight(.medium))
                .lineLimit(1)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(board.color.color.opacity(0.14), in: Capsule())
        .overlay(Capsule().strokeBorder(board.color.color.opacity(0.35), lineWidth: 0.5))
    }
}
