import Foundation
import MetalKit
import MetalPerformanceShaders
import Music
import simd

private struct Surfaces {
    static let samples = 4
    let color, depth, bloom, blur, multi: MTLTexture
    let filter: MPSImageGaussianBlur
    init(_ device: MTLDevice, width: Int, height: Int) throws {
        func texture(_ format: MTLPixelFormat, _ stride: Int, _ usage: MTLTextureUsage, msaa: Bool = false) throws
            -> MTLTexture
        {
            let d = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: format, width: max(1, width / stride), height: max(1, height / stride),
                mipmapped: false)
            d.storageMode = .private
            if msaa {
                d.textureType = .type2DMultisample
                d.sampleCount = Self.samples
                d.storageMode = device.hasUnifiedMemory ? .memoryless : .private
            }
            d.usage = usage
            guard let t = device.makeTexture(descriptor: d) else {
                throw StudioError.message("Insufficient video memory.")
            }
            return t
        }
        color = try texture(.rgba16Float, 1, [.renderTarget, .shaderRead])
        depth = try texture(.depth32Float, 1, [.renderTarget], msaa: true)
        multi = try texture(.rgba16Float, 1, [.renderTarget], msaa: true)
        bloom = try texture(.rgba16Float, 4, [.renderTarget, .shaderRead])
        blur = try texture(.rgba16Float, 4, [.shaderWrite, .shaderRead])
        filter = MPSImageGaussianBlur(device: device, sigma: max(1.7, Float(height) * 0.0045))
        filter.edgeMode = .clamp
    }
}

/// One renderer per live window or offline export, serialized by its owner.
package final class Renderer {
    private static let framesInFlight = 3
    package let device: MTLDevice
    package let scene = Constellation()
    private let queue: MTLCommandQueue
    private let sky: MTLTexture
    private let space, solid, hit, highlight, composite: MTLRenderPipelineState
    private let zTest: MTLDepthStencilState
    private let vertices: MTLBuffer
    private let indices: MTLBuffer
    private let count: Int
    private var frame: Surfaces?
    private var buffers: [MTLBuffer] = []
    private var next = 0

    package init(device given: MTLDevice? = nil) throws {
        guard let device = given ?? MTLCreateSystemDefaultDevice(),
            let queue = device.makeCommandQueue(maxCommandBufferCount: Self.framesInFlight)
        else {
            throw StudioError.message("A Metal-compatible device is required to draw the stage.")
        }
        self.device = device
        self.queue = queue
        let code = try String(contentsOf: Assets.url("Stage.metal"), encoding: .utf8)
        let options = MTLCompileOptions()
        options.languageVersion = .version3_1
        options.preprocessorMacros = Shader.macros
        let library = try device.makeLibrary(source: code, options: options)
        func pipeline(
            _ vertex: String, _ fragment: String, depth: Bool = false, additive: Bool = false,
            format: MTLPixelFormat = .rgba16Float
        ) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: vertex)
            d.fragmentFunction = library.makeFunction(name: fragment)
            d.colorAttachments[0].pixelFormat = format
            if additive {
                d.colorAttachments[0].isBlendingEnabled = true
                d.colorAttachments[0].sourceRGBBlendFactor = .one
                d.colorAttachments[0].destinationRGBBlendFactor = .one
                d.colorAttachments[0].sourceAlphaBlendFactor = .zero
                d.colorAttachments[0].destinationAlphaBlendFactor = .one
            }
            d.rasterSampleCount = depth ? Surfaces.samples : 1
            d.depthAttachmentPixelFormat = depth ? .depth32Float : .invalid
            return try device.makeRenderPipelineState(descriptor: d)
        }
        space = try pipeline("fullscreen", "background", depth: true)
        solid = try pipeline("solidVertex", "solidFragment", depth: true)
        hit = try pipeline("hitVertex", "hitFragment", depth: true, additive: true)
        highlight = try pipeline("fullscreen", "extractBloom")
        composite = try pipeline("fullscreen", "resolveScene", format: .bgra8Unorm)
        let d = MTLDepthStencilDescriptor()
        d.depthCompareFunction = .greater
        d.isDepthWriteEnabled = true
        guard let z = device.makeDepthStencilState(descriptor: d) else {
            throw StudioError.message("Cannot prepare depth buffer.")
        }
        zTest = z
        let mesh = Self.roundedMesh()
        count = mesh.indices.count
        guard
            let verts = device.makeBuffer(
                bytes: mesh.vertices, length: MemoryLayout<Vertex>.stride * mesh.vertices.count,
                options: .storageModeShared),
            let tris = device.makeBuffer(
                bytes: mesh.indices, length: MemoryLayout<UInt16>.stride * count, options: .storageModeShared)
        else {
            throw StudioError.message("Cannot prepare note geometry.")
        }
        vertices = verts
        indices = tris
        for _ in 0..<Self.framesInFlight {
            guard
                let stream = device.makeBuffer(
                    length: MemoryLayout<Instance>.stride * Constellation.maxInstances, options: .storageModeShared)
            else {
                throw StudioError.message("Cannot prepare the GPU note stream.")
            }
            buffers.append(stream)
        }
        guard let paint = library.makeFunction(name: "paintSky"), let job = queue.makeCommandBuffer() else {
            throw StudioError.message("Stage shaders missing.")
        }
        let program = try device.makeComputePipelineState(function: paint)
        let sd = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba16Float, width: 2048, height: 1152, mipmapped: false)
        sd.storageMode = .private
        sd.usage = [.shaderRead, .shaderWrite]
        guard let texture = device.makeTexture(descriptor: sd), let compute = job.makeComputeCommandEncoder() else {
            throw StudioError.message("Cannot generate the sky texture.")
        }
        sky = texture
        compute.setComputePipelineState(program)
        compute.setTexture(sky, index: 0)
        compute.dispatchThreads(
            MTLSize(width: sd.width, height: sd.height, depth: 1),
            threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        compute.endEncoding()
        job.commit()
    }

    private static func roundedMesh() -> (vertices: [Vertex], indices: [UInt16]) {
        var grid: [Vertex] = []
        var triangles: [UInt16] = []
        let axis: [Float] = [-1, -0.63, -0.3, -0.0, 0.0, 0.3, 0.63, 1]
        for face in 0..<6 {
            let normal = face / 2
            let u = (normal + 1) % 3
            let v = (normal + 2) % 3
            for y in axis.indices {
                for x in axis.indices {
                    var point = SIMD4<Float>.zero
                    point[normal] = face % 2 == 0 ? 1 : -1
                    point[u] = axis[x]
                    point[v] = axis[y]
                    let side = SIMD4<Float>(
                        point.x.sign == .minus ? -1 : 1, point.y.sign == .minus ? -1 : 1,
                        point.z.sign == .minus ? -1 : 1, 0)
                    grid.append(Vertex(dir: point, side: side))
                    if x > 0 && y > 0 {
                        let j = UInt16(grid.count - 1)
                        let k = j - UInt16(axis.count)
                        triangles += [j, k, k - 1, j, k - 1, j - 1]
                    }
                }
            }
        }
        return (grid, triangles)
    }

    package func texture(width: Int, height: Int) throws -> MTLTexture {
        let d = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        d.storageMode = .shared
        d.usage = .renderTarget
        guard let texture = device.makeTexture(descriptor: d) else {
            throw StudioError.message("Cannot allocate the stage.")
        }
        return texture
    }

    @discardableResult
    package func render(
        into output: MTLTexture, present: CAMetalDrawable? = nil, beat: Double, time: Double,
        lens: Lens = Lens(), focus: String? = nil, wait: Bool = false,
        completion: (@Sendable (Double) -> Void)? = nil
    ) throws -> Double {
        let width = output.width
        let height = output.height
        if frame?.color.width != width || frame?.color.height != height {
            frame = try Surfaces(device, width: width, height: height)
        }
        guard let f = frame, let job = queue.makeCommandBuffer() else {
            throw StudioError.message("No available frame buffer.")
        }
        let aspect = Float(width) / Float(height)
        let y = min(1.035, aspect * 0.94) * lens.zoom
        let x = lens.mode == .halo ? y / aspect : min(1.045, max(0.61, 1.65 / aspect)) * lens.zoom
        scene.populate(
            at: Float(beat), time: Float(time), view: present == nil ? nil : SIMD2(x, y), lens: lens, focus: focus)
        let camera = Camera(
            canvas: SIMD4(Float(width), Float(height), x, y),
            timing: SIMD4(scene.lastBeat, scene.light, Float(time) * lens.motion, lens.roll),
            center: SIMD4(lens.offset.x, lens.offset.y, lens.glow, Float(lens.mode.rawValue)),
            rings: lens.rings ? 1 : 0)
        func pass(
            _ texture: MTLTexture, _ state: MTLRenderPipelineState, _ textures: [MTLTexture], depth: Bool = false
        ) throws -> MTLRenderCommandEncoder {
            let p = MTLRenderPassDescriptor()
            p.colorAttachments[0].texture = texture
            p.colorAttachments[0].loadAction = .dontCare
            p.colorAttachments[0].storeAction = .store
            if depth {
                p.colorAttachments[0].texture = f.multi
                p.colorAttachments[0].resolveTexture = texture
                p.colorAttachments[0].storeAction = .multisampleResolve
                p.depthAttachment.texture = f.depth
                p.depthAttachment.clearDepth = 0
                p.depthAttachment.loadAction = .clear
                p.depthAttachment.storeAction = .dontCare
            }
            guard let e = job.makeRenderCommandEncoder(descriptor: p) else {
                throw StudioError.message("Metal render pass failed.")
            }
            e.setRenderPipelineState(state)
            var uniform = camera
            e.setFragmentBytes(
                &uniform, length: MemoryLayout<Camera>.stride, index: Shader.Buffer.camera.rawValue)
            for (i, t) in textures.enumerated() { e.setFragmentTexture(t, index: i) }
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            return e
        }

        let draw = try pass(f.color, space, [sky], depth: true)
        if !scene.instances.isEmpty {
            let buffer = buffers[next]
            next = (next + 1) % buffers.count
            scene.instances.withUnsafeBytes { bytes in
                buffer.contents().copyMemory(from: bytes.baseAddress!, byteCount: bytes.count)
            }
            draw.setRenderPipelineState(solid)
            draw.setDepthStencilState(zTest)
            var u = camera
            draw.setVertexBytes(&u, length: MemoryLayout<Camera>.stride, index: Shader.Buffer.camera.rawValue)
            draw.setVertexBuffer(vertices, offset: 0, index: Shader.Buffer.vertices.rawValue)
            draw.setVertexBuffer(buffer, offset: 0, index: Shader.Buffer.instances.rawValue)
            draw.drawIndexedPrimitives(
                type: .triangle, indexCount: count, indexType: .uint16, indexBuffer: indices,
                indexBufferOffset: 0, instanceCount: scene.instances.count)
            if lens.glow > 0 && scene.light > 0.015 {
                draw.setRenderPipelineState(hit)
                draw.setDepthStencilState(nil)
                draw.drawPrimitives(
                    type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: scene.instances.count)
            }
        }
        draw.endEncoding()
        try pass(f.bloom, highlight, [f.color]).endEncoding()
        f.filter.encode(commandBuffer: job, sourceTexture: f.bloom, destinationTexture: f.blur)
        try pass(output, composite, [f.color, f.blur]).endEncoding()
        if let completion { job.addCompletedHandler { buffer in completion(buffer.gpuEndTime) } }
        if let present { job.present(present) }
        job.commit()
        if wait {
            job.waitUntilCompleted()
            if let error = job.error { throw error }
            return (job.gpuEndTime - job.gpuStartTime) * 1000
        }
        return 0
    }

    package func still(_ texture: MTLTexture) throws -> CGImage {
        let w = texture.width
        let h = texture.height
        var data = Data(count: w * h * 4)
        data.withUnsafeMutableBytes { p in
            texture.getBytes(p.baseAddress!, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        }
        let bitmap = CGBitmapInfo.byteOrder32Little.union(
            CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue))
        guard let provider = CGDataProvider(data: data as CFData),
            let image = CGImage(
                width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 4 * w,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: bitmap, provider: provider,
                decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else {
            throw StudioError.message("Cannot read the rendered frame.")
        }
        return image
    }
}
