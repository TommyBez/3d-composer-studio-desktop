import Foundation

extension Comparable {
    package func clamped(_ low: Self, _ high: Self) -> Self { min(high, max(self, low)) }
    package func clamped(to range: ClosedRange<Self>) -> Self { clamped(range.lowerBound, range.upperBound) }
}
extension Double {
    package var short: String {
        if self == rounded(), abs(self) < 1e10 { return String(Int(self)) }
        var result = String(format: "%.4f", locale: Locale(identifier: "en_US_POSIX"), self)
        while result.last == "0" { result.removeLast() }
        if result.last == "." { result.removeLast() }
        return result
    }
}
extension Collection<Double> {
    var median: Double {
        let v = sorted()
        return v.isEmpty ? 0 : v[v.count / 2]
    }
}
