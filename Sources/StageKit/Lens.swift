package struct Lens: Equatable, Sendable {
    package enum Mode: Int, CaseIterable, Sendable {
        case nebula, polar, solar, halo
        package var label: String {
            switch self {
            case .nebula: "Nebula"
            case .polar: "Polar night"
            case .solar: "Solar flare"
            case .halo: "Halo"
            }
        }
    }
    package var zoom: Float = 1
    package var roll: Float = 0
    package var offset = SIMD2<Float>.zero
    package var motion: Float = 1
    package var glow: Float = 1
    package var mode = Mode.nebula
    package var rings = true
    package init() {}
}
