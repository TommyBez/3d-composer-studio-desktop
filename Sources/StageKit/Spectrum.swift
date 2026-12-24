package enum Spectrum {
    private static let colors: [UInt32] = [
        0xFF7E6C, 0x4CDAFF, 0xFFB64B, 0x61E5AE, 0xAD92FF, 0xFFE979, 0x7FA2FF, 0xF780CE,
        0xD5FB6B, 0x45E5DD, 0xFF8FAD, 0xC594FA, 0x81CEFF, 0xFFA870, 0x9FE59B, 0xA6BDF0,
    ]
    package static func hex(_ index: Int) -> UInt32 { colors[max(0, index) % colors.count] }
    static func rgb(_ index: Int) -> SIMD3<Float> {
        let c = hex(index)
        return SIMD3(Float(c >> 16), Float((c >> 8) & 255), Float(c & 255)) / 255
    }
}
