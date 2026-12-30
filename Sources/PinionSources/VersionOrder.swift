import Foundation

/// Compares versions as people write them, such as `1.10`, `v2.0-beta3` or `20.10.4 (5.2)`.
public enum VersionOrder {
    private enum Part: Equatable {
        case number(Int)
        case word(String)
    }

    public static func compare(_ one: String, _ two: String) -> ComparisonResult {
        let a = parts(one), b = parts(two)
        for index in 0..<max(a.count, b.count) {
            let result = compare(index < a.count ? a[index] : nil, index < b.count ? b[index] : nil)
            if result != .orderedSame { return result }
        }
        return .orderedSame
    }

    public static func isNewer(_ one: String, than two: String) -> Bool { compare(one, two) == .orderedDescending }

    private static func compare(_ one: Part?, _ two: Part?) -> ComparisonResult {
        func order(_ a: Int, _ b: Int) -> ComparisonResult { a == b ? .orderedSame : a < b ? .orderedAscending : .orderedDescending }
        switch (one, two) {
        case (.number(let a)?, .number(let b)?): return order(a, b)
        case (.word(let a)?, .word(let b)?): return a.compare(b)
        // 1.0 and 1.0.0 are the same, and 1.0-beta comes before 1.0.
        case (.number(let a)?, nil): return order(a, 0)
        case (nil, .number(let b)?): return order(0, b)
        case (.word(let a)?, nil): return isEarly(a) ? .orderedAscending : .orderedDescending
        case (nil, .word(let b)?): return isEarly(b) ? .orderedDescending : .orderedAscending
        case (.number?, .word(let b)?): return isEarly(b) ? .orderedDescending : .orderedAscending
        case (.word(let a)?, .number?): return isEarly(a) ? .orderedAscending : .orderedDescending
        case (nil, nil): return .orderedSame
        }
    }

    private static func isEarly(_ word: String) -> Bool { ["a", "alpha", "b", "beta", "dev", "pre", "preview", "rc"].contains(word) }

    /// Anything before the first digit is left out, as in `v1.2` or `App-1.2`.
    private static func parts(_ version: String) -> [Part] {
        var result: [Part] = []
        var run = ""
        func finish() {
            if let number = Int(run) { result.append(.number(number)) } else if !run.isEmpty { result.append(.word(run)) }
            run = ""
        }
        for character in version.lowercased().drop(while: { !$0.isASCIIDigit }) {
            guard character.isASCIIDigit || character.isLetter else { finish(); continue }
            if let last = run.last, last.isASCIIDigit != character.isASCIIDigit { finish() }
            run.append(character)
        }
        finish()
        return result
    }
}

private extension Character {
    var isASCIIDigit: Bool { ("0"..."9").contains(self) }
}
