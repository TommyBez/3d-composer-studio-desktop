import Foundation

// Everything Stage.metal shares with Swift. The shader is compiled at run time
// with `Shader.macros`, and asserts that its structs have the same sizes.

struct Vertex {
    let dir, side: SIMD4<Float>
}

struct Camera {
    var canvas: SIMD4<Float>  // pixels, perspective
    var timing: SIMD4<Float>  // score position, attack, drift, roll
    var center: SIMD4<Float>  // pan, bloom, colourway
    var rings: Float
}

struct Instance {
    var position: SIMD4<Float>  // centre, twist
    var radius: SIMD4<Float>  // half sizes and bevel
    var color: SIMD4<Float>  // RGB, brightness
    var detail: SIMD4<Float>  // surface, highlight, roll, stable variation
}

enum Surface: Int, CaseIterable {
    case plain, orb, glass
}

enum Shader {
    enum Buffer: Int, CaseIterable {
        case camera, vertices, instances
    }
    static let strikeDepth: Float = 1.24
    static let depthPerBeat: Float = 0.59

    static var macros: [String: NSObject] {
        var values = [
            "STRIKE_DEPTH": "\(strikeDepth)", "DEPTH_PER_BEAT": "\(depthPerBeat)",
            "VERTEX_SIZE": "\(MemoryLayout<Vertex>.stride)", "CAMERA_SIZE": "\(MemoryLayout<Camera>.stride)",
            "INSTANCE_SIZE": "\(MemoryLayout<Instance>.stride)",
        ]
        for mode in Lens.Mode.allCases { values["LIGHT_\(mode)".uppercased()] = "\(mode.rawValue)" }
        for surface in Surface.allCases { values["SURFACE_\(surface)".uppercased()] = "\(surface.rawValue)" }
        for buffer in Buffer.allCases { values["BUFFER_\(buffer)".uppercased()] = "\(buffer.rawValue)" }
        return values.mapValues { $0 as NSString }
    }
}
