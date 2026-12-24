import Foundation

package struct ExpressionCurve: Sendable, Equatable {
    package enum Lane: String, CaseIterable, Sendable {
        case pitch = "Pitch"
        case pressure = "Pressure"
        package var limit: ClosedRange<Double> {
            let range = self == .pitch ? Expression.centsRange : Expression.pressureRange
            return Double(range.lowerBound)...Double(range.upperBound)
        }
        package var neutral: Double {
            Double(self == .pitch ? Expression.neutral.cents : Expression.neutral.pressure)
        }
    }
    package enum Shape: String, CaseIterable, Sendable {
        case vibrato, slide, crescendo, swell, flat
        package var lane: Lane? {
            switch self {
            case .vibrato, .slide: .pitch
            case .crescendo, .swell: .pressure
            case .flat: nil
            }
        }
    }
    package private(set) var points: [Expression]
    package init(_ note: Note) {
        let path = note.expression ?? []
        if path.count >= 32 {
            points = path
            return
        }
        let n = path.count < 2 ? 48 : (path.count - 1) * ((Expression.maxPoints - 1) / (path.count - 1)) + 1
        points = (0..<n)
            .map { i in
                guard path.count > 1 else { return Expression.neutral }
                let x = Double(i * (path.count - 1)) / Double(n - 1)
                let j = Int(x)
                let a = path[j]
                let b = path[min(path.count - 1, j + 1)]
                func between(_ l: Int16, _ r: Int16) -> Int16 {
                    Int16((Double(l) + (x - Double(j)) * Double(r - l)).rounded())
                }
                return Expression(cents: between(a.cents, b.cents), pressure: between(a.pressure, b.pressure))
            }
    }
    package var value: [Expression]? { points.allSatisfy { $0 == Expression.neutral } ? nil : points }
    package func level(_ lane: Lane, at index: Int) -> Double {
        lane == .pitch ? Double(points[index].cents) : Double(points[index].pressure)
    }
    private mutating func set(_ lane: Lane, _ i: Int, _ value: Double) {
        let v = Int16(value.clamped(to: lane.limit).rounded())
        let old = points[i]
        points[i] =
            lane == .pitch
            ? Expression(cents: v, pressure: old.pressure) : Expression(cents: old.cents, pressure: v)
    }
    package mutating func draw(_ lane: Lane, from a: (Double, Double), to b: (Double, Double)) {
        guard a.0.isFinite, a.1.isFinite, b.0.isFinite, b.1.isFinite else { return }
        func index(_ x: Double) -> Int { Int((x.clamped(0, 1) * Double(points.count - 1)).rounded()) }
        let start = index(a.0)
        let end = index(b.0)
        if start == end {
            set(lane, end, b.1)
            return
        }
        for i in min(start, end)...max(start, end) {
            let f = Double(i - start) / Double(end - start)
            set(lane, i, a.1 * (1 - f) + b.1 * f)
        }
    }
    package mutating func apply(_ shape: Shape, to lane: Lane, duration: Double) {
        let cycles = min(Double(points.count) / 5, max(1, (duration * 5.45).rounded()))
        for i in points.indices {
            let t = Double(i) / Double(points.count - 1)
            let y: Double
            switch shape {
            case .vibrato: y = 22 * min(1, t * 3.5, (1 - t) * 9) * sin(2 * Double.pi * t * cycles)
            case .slide: y = -112 * pow(max(0, 1 - t * 3.6), 2)
            case .crescendo: y = 55 + 72 * t
            case .swell: y = 56 + 67 * sin(.pi * t)
            case .flat: y = lane.neutral
            }
            set(lane, i, y)
        }
    }
}
