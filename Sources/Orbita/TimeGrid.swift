import Foundation

/// Steps in beats. A step of 0 leaves every time where it is.
struct TimeGrid {
    let step: Double
    func nearest(_ at: Double) -> Double { step > 0 ? (at / step).rounded() * step : at }
    /// The start of the cell that contains a time.
    func cell(_ at: Double) -> Double { step > 0 ? floor(at / step) * step : at }
}
struct NoteValue {
    let beats: Double
    let label: String
    static let grid = [
        NoteValue(beats: 1, label: "1/4"), NoteValue(beats: 0.5, label: "1/8"),
        NoteValue(beats: 1.0 / 3, label: "1/8 T"), NoteValue(beats: 0.25, label: "1/16"),
        NoteValue(beats: 1.0 / 6, label: "1/16 T"), NoteValue(beats: 0.125, label: "1/32"),
    ]
    static let lengths = [
        NoteValue(beats: 0.125, label: "1/32"), NoteValue(beats: 0.25, label: "1/16"),
        NoteValue(beats: 0.5, label: "1/8"), NoteValue(beats: 1, label: "1/4"), NoteValue(beats: 2, label: "1/2"),
        NoteValue(beats: 4, label: "1"),
    ]
}
