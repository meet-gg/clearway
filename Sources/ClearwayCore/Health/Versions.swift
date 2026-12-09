import Foundation

/// Lenient version comparison for app versions ("1.2.10", "2024.3", "5.0 (1234)", "1.0b3").
public enum Versions {
    /// Splits a version into numeric components. Stops at the first character that isn't a digit or dot,
    /// so "1.2.3 (456)" → [1,2,3] and "4.1b2" → [4,1].
    public static func numericParts(_ v: String) -> [Int] {
        let trimmed = v.trimmingCharacters(in: .whitespaces)
        var s = Substring(trimmed)
        if s.first == "v" || s.first == "V" { s = s.dropFirst() }
        var parts: [Int] = []
        var current = ""
        for ch in s {
            if ch.isASCII && ch.isNumber { current.append(ch) }
            else if ch == "." {
                parts.append(Int(current) ?? 0); current = ""
            } else { break }
        }
        if !current.isEmpty { parts.append(Int(current) ?? 0) }
        // Drop a trailing empty component created by "1.2."
        return parts
    }

    /// The leading "1.2.3" part of a string such as a Homebrew cask version "1.2.3,456:abc".
    public static func leadingNumeric(_ v: String) -> String {
        numericParts(v).map(String.init).joined(separator: ".")
    }

    /// True if the string has no usable numbers (e.g. Homebrew's "latest").
    public static func isComparable(_ v: String) -> Bool { !numericParts(v).isEmpty }

    /// Compares numerically, padding with zeros ("1.2" == "1.2.0").
    /// When the numbers are equal, a pre-release marker (a, b, beta, rc) sorts lower than none.
    public static func compare(_ a: String, _ b: String) -> ComparisonResult {
        let pa = numericParts(a), pb = numericParts(b)
        let n = max(pa.count, pb.count)
        for i in 0..<n {
            let x = i < pa.count ? pa[i] : 0
            let y = i < pb.count ? pb[i] : 0
            if x < y { return .orderedAscending }
            if x > y { return .orderedDescending }
        }
        let preA = isPrerelease(a), preB = isPrerelease(b)
        if preA && !preB { return .orderedAscending }
        if !preA && preB { return .orderedDescending }
        return .orderedSame
    }

    public static func isNewer(_ candidate: String, than installed: String) -> Bool {
        compare(candidate, installed) == .orderedDescending
    }

    static func isPrerelease(_ v: String) -> Bool {
        let l = v.lowercased()
        let nums = leadingNumeric(v)
        guard let range = l.range(of: nums.isEmpty ? "" : nums) else { return false }
        let tail = l[range.upperBound...].trimmingCharacters(in: .whitespaces)
        if tail.hasPrefix("(") { return false }      // build number, not a pre-release
        return tail.hasPrefix("a") || tail.hasPrefix("b") || tail.hasPrefix("rc") || tail.hasPrefix("-beta")
            || tail.hasPrefix("-alpha") || tail.hasPrefix("-rc") || tail.hasPrefix(" beta")
    }
}
