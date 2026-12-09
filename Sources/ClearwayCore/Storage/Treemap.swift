import Foundation
import CoreGraphics

/// Squarified treemap layout (Bruls, Huizing and van Wijk, 2000).
/// Pure: sizes in, rectangles out, in the same order as the input.
public enum Treemap {
    /// Lays out `sizes` inside `rect`. Each returned rect's area is proportional to its size.
    /// Zero or negative sizes get an empty rect at `rect.origin`.
    public static func squarify(sizes: [Double], in rect: CGRect) -> [CGRect] {
        var result = Array(repeating: CGRect(origin: rect.origin, size: .zero), count: sizes.count)
        let total = sizes.reduce(0) { $0 + max(0, $1) }
        guard total > 0, rect.width > 0, rect.height > 0 else { return result }

        let scale = Double(rect.width * rect.height) / total
        // Largest first: gives the best aspect ratios.
        let items: [(index: Int, area: Double)] = sizes.enumerated()
            .filter { $0.element > 0 }
            .map { ($0.offset, $0.element * scale) }
            .sorted { $0.area > $1.area }

        var remaining = rect
        var row: [(index: Int, area: Double)] = []
        var i = 0
        while i < items.count {
            let item = items[i]
            let side = Double(min(remaining.width, remaining.height))
            if row.isEmpty || worst(row + [item], side: side) <= worst(row, side: side) {
                row.append(item)
                i += 1
            } else {
                remaining = layout(row, in: remaining, into: &result)
                row.removeAll()
            }
        }
        if !row.isEmpty { _ = layout(row, in: remaining, into: &result, isLast: true) }
        return result
    }

    /// Highest aspect ratio in a row laid along a side of length `side`.
    static func worst(_ row: [(index: Int, area: Double)], side: Double) -> Double {
        guard side > 0 else { return .infinity }
        let s = row.reduce(0) { $0 + $1.area }
        guard s > 0, let mx = row.map(\.area).max(), let mn = row.map(\.area).min(), mn > 0 else { return .infinity }
        let side2 = side * side
        return max(side2 * mx / (s * s), (s * s) / (side2 * mn))
    }

    /// Places a row along the shorter side of `rect` and returns what's left.
    static func layout(_ row: [(index: Int, area: Double)], in rect: CGRect, into result: inout [CGRect], isLast: Bool = false) -> CGRect {
        let s = row.reduce(0) { $0 + $1.area }
        if rect.width >= rect.height {
            // Vertical strip on the left.
            let w = isLast ? Double(rect.width) : min(Double(rect.width), s / Double(rect.height))
            var y = Double(rect.minY)
            for (k, item) in row.enumerated() {
                let h = (k == row.count - 1) ? Double(rect.maxY) - y : item.area / w
                result[item.index] = CGRect(x: Double(rect.minX), y: y, width: w, height: max(0, h))
                y += h
            }
            return CGRect(x: Double(rect.minX) + w, y: Double(rect.minY), width: max(0, Double(rect.width) - w), height: Double(rect.height))
        } else {
            // Horizontal strip on top.
            let h = isLast ? Double(rect.height) : min(Double(rect.height), s / Double(rect.width))
            var x = Double(rect.minX)
            for (k, item) in row.enumerated() {
                let w = (k == row.count - 1) ? Double(rect.maxX) - x : item.area / h
                result[item.index] = CGRect(x: x, y: Double(rect.minY), width: max(0, w), height: h)
                x += w
            }
            return CGRect(x: Double(rect.minX), y: Double(rect.minY) + h, width: Double(rect.width), height: max(0, Double(rect.height) - h))
        }
    }
}
