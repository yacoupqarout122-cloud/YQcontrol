// Added for YQcontrol (2026).

import Foundation

/// Spoken or written words in a form that can be compared, for English and Arabic.
public enum SpokenText {
    /// Lower case, without apostrophes, and with the Arabic spellings that speech recognisers and
    /// people mix made the same: "أغلق" and "اغلق", "كمّل" and "كمل", "دقيقة" and "دقيقه", "١٠" and "10".
    public static func folded(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in text.lowercased().unicodeScalars {
            switch scalar.value {
            case 0x27, 0x2019, 0x640, 0x64B...0x65F, 0x670:
                continue
            case 0x622, 0x623, 0x625, 0x671:
                scalars.append("\u{627}")
            case 0x629:
                scalars.append("\u{647}")
            case 0x649:
                scalars.append("\u{64A}")
            case 0x660...0x669:
                if let digit = Unicode.Scalar(scalar.value - 0x660 + 0x30) { scalars.append(digit) }
            default:
                scalars.append(scalar)
            }
        }
        return String(scalars)
    }

    /// The words of `text`, folded, without punctuation.
    public static func words(_ text: String) -> [String] {
        folded(text).split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    }

    /// Whether `text` is mostly Arabic, which decides the voice that reads it out.
    public static func isArabic(_ text: String) -> Bool {
        let letters = text.unicodeScalars.filter(\.properties.isAlphabetic)
        let arabic = letters.filter { (0x600...0x6FF).contains($0.value) }
        return arabic.count * 2 > letters.count
    }
}
