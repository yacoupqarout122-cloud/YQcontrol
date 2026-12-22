// Added for YQcontrol (2026).

import Foundation

/// Numbers as they are spoken in English and Arabic, spelled as `SpokenText` folds them.
enum SpokenNumber {
    static func value(_ word: String) -> Double? {
        Double(word) ?? names[word]
    }

    /// The number that starts at `index`, which may take two words ("forty five", "خمسه وعشرين"), and
    /// the index after it.
    static func read(_ words: [String], at index: Int) -> (value: Double, next: Int)? {
        guard index < words.count, let first = value(words[index]) else { return nil }
        guard index + 1 < words.count else { return (first, index + 1) }
        let following = words[index + 1]
        if first >= 20, first < 100, first.truncatingRemainder(dividingBy: 10) == 0, Double(words[index]) == nil,
           let ones = names[following], ones < 10 {
            return (first + ones, index + 2)
        }
        if first < 10, following.hasPrefix("و"), let tens = names[String(following.dropFirst())], tens >= 20 {
            return (first + tens, index + 2)
        }
        return (first, index + 1)
    }

    private static let names: [String: Double] = [
        "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
        "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16, "seventeen": 17,
        "eighteen": 18, "nineteen": 19, "twenty": 20, "thirty": 30, "forty": 40, "fourty": 40, "fifty": 50, "sixty": 60, "ninety": 90,
        "واحد": 1, "واحده": 1, "اثنين": 2, "ثنين": 2, "تنتين": 2, "ثلاث": 3, "ثلاثه": 3, "تلات": 3, "تلاته": 3, "اربع": 4, "اربعه": 4,
        "خمس": 5, "خمسه": 5, "ست": 6, "سته": 6, "سبع": 7, "سبعه": 7, "ثمان": 8, "ثماني": 8, "ثمانيه": 8, "تمن": 8, "تسع": 9, "تسعه": 9,
        "عشر": 10, "عشره": 10, "خمسطعش": 15, "خمستعشر": 15, "عشرين": 20, "ثلاثين": 30, "تلاتين": 30, "اربعين": 40, "خمسين": 50, "ستين": 60,
    ]
}
