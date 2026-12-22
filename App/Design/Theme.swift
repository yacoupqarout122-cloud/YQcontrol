// Added for YQcontrol (2026).

import SwiftUI
import UIKit

/// The colours of the design: charcoal cards on a pale, moving background.
enum Theme {
    /// Text and icons on the background and on paper.
    static let ink = adaptive(0x2A2A2D, 0xF3F4F7)
    static let quiet = adaptive(0x666A75, 0xA6AAB4)
    static let faint = adaptive(0xC6CCD8, 0x4C4E58)
    static let canvas = adaptive(0xF6F8FC, 0x121214)
    /// White cards and fields.
    static let paper = adaptive(0xFFFFFF, 0x1F1F23)
    static let mist = adaptive(0xEAEFFC, 0x2A2C37)
    /// The charcoal cards, dark in both appearances.
    static let card = adaptive(0x2A2A2D, 0x2B2B31)
    /// The typing field, which lies over a charcoal card.
    static let field = adaptive(0xFFFFFF, 0x3D3E48)
    /// Filled buttons and marks, and what is written on them.
    static let solid = adaptive(0x2A2A2D, 0xF3F4F7)
    static let onSolid = adaptive(0xFFFFFF, 0x2A2A2D)
    /// What stands on a white disc or button.
    static let coal = Color(uiColor: UIColor(rgb: 0x2A2A2D))
    /// The steel-blue ring around the Talk button.
    static let ring = adaptive(0xA9C3CE, 0x7696A4)
    static let toggle = adaptive(0x2A2A2D, 0x7696A4)
    static let danger = adaptive(0xC4453B, 0xFF9D94)

    static func tint(for phase: SessionController.Phase) -> Color {
        switch phase {
        case .listening: Color(uiColor: UIColor(rgb: 0xA6D8E8))
        case .thinking: Color(uiColor: UIColor(rgb: 0xC4C2F8))
        case .acting: Color(uiColor: UIColor(rgb: 0xA9CBFF))
        case .confirming: Color(uiColor: UIColor(rgb: 0xFFC681))
        case .done: Color(uiColor: UIColor(rgb: 0xA6E4B8))
        case .error: Color(uiColor: UIColor(rgb: 0xFFA79F))
        }
    }

    static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(rgb: dark) : UIColor(rgb: light) })
    }
}

extension UIColor {
    convenience init(rgb: UInt32) {
        self.init(red: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255,
                  blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
    }
}

/// How the app looks: as designed (light), dark, or as the iPhone is set.
enum Appearance: String, CaseIterable {
    case light, dark, system

    static let key = "appearance"

    var title: String {
        switch self {
        case .light: "Light"
        case .dark: "Dark"
        case .system: "Automatic"
        }
    }

    var scheme: ColorScheme? {
        switch self {
        case .light: .light
        case .dark: .dark
        case .system: nil
        }
    }
}

extension Font {
    enum YQWeight: String {
        case medium = "Montserrat-Medium", semibold = "Montserrat-SemiBold", bold = "Montserrat-Bold"
    }

    /// Montserrat, growing with the text size set on the iPhone.
    static func yq(_ size: CGFloat, _ weight: YQWeight = .medium, relativeTo style: TextStyle = .body) -> Font {
        .custom(weight.rawValue, size: size, relativeTo: style)
    }
}
