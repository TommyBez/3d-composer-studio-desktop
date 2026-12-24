package struct Parameter<Root>: Sendable {
    package enum Unit: Sendable {
        case percent, decibels
        var scale: Double { self == .percent ? 100 : 1 }
    }
    /// The composer's command, and the label in its score.
    package let name: String
    package let path: WritableKeyPath<Root, Double> & Sendable
    package let range: ClosedRange<Double>
    package let unit: Unit
    init(
        _ name: String, _ path: WritableKeyPath<Root, Double> & Sendable, _ range: ClosedRange<Double> = 0...1,
        _ unit: Unit = .percent
    ) {
        self.name = name
        self.path = path
        self.range = range
        self.unit = unit
    }
    func accepts(_ root: Root) -> Bool { range.contains(root[keyPath: path]) }
    func written(_ root: Root) -> String {
        let value = root[keyPath: path] * unit.scale
        return unit == .percent ? String(Int(value.rounded())) : value.short
    }
}

extension Array {
    package subscript<Root>(_ path: KeyPath<Root, Double>) -> Element where Element == Parameter<Root> {
        first { $0.path == path }!
    }
}
