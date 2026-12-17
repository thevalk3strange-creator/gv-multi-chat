import SwiftUI
import AppKit

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r, g, b: UInt64
        switch cleaned.count {
        case 6:
            (r, g, b) = ((int >> 16) & 0xFF, (int >> 8) & 0xFF, int & 0xFF)
        default:
            (r, g, b) = (0, 104, 255)
        }
        self.init(
            .sRGB,
            red: Double(r) / 255.0,
            green: Double(g) / 255.0,
            blue: Double(b) / 255.0,
            opacity: 1.0
        )
    }
}

enum AccountColorPalette {
    static let presets: [(name: String, hex: String)] = [
        ("Zalo Blue", "#0068FF"),
        ("Ocean Blue", "#0084FF"),
        ("Royal Indigo", "#1456F0"),
        ("Tangerine", "#FF6B2C"),
        ("Emerald", "#10B981"),
        ("Violet", "#5E5CE6"),
        ("Rose", "#EC4899"),
        ("Slate", "#64748B")
    ]
}
