import Foundation

/// Labs run from the repository root.
package enum Evidence {
    package static let folder = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        .appendingPathComponent(".build/evidence", isDirectory: true)
}

package struct Percentiles {
    private let sorted: [Double]
    package init(_ values: [Double]) { sorted = values.sorted() }
    package subscript(_ percent: Int) -> Double { sorted[percent * sorted.count / 100] }
    package var max: Double { sorted.last! }
}
