import AppKit
import Metal
import MetalPerformanceShaders
import QuartzCore
import simd

/// Baked result of Tools/crumple.cpp: a sheet being crumpled into a ball, frame by frame,
/// plus the shape it has when somebody unfolds it again ("relief").
final class CrumpleClip {
    let n: Int
    let frames: Int
    let pos: [SIMD4<Float>]     // xyz + front occlusion, frame after frame
    let back: [Float]           // occlusion of the paper's back
    let crease: [Float]
    var reliefStart: Int { frames * n * n }

    static let count = 3
    private static var cache: [Int: CrumpleClip] = [:]
    static func variant(_ v: Int) -> CrumpleClip {
        let k = abs(v) % count
        if let c = cache[k] { return c }
        let c = CrumpleClip(url: Bundle.main.url(forResource: "crumple\(k + 1)", withExtension: "bin")!)
        cache[k] = c
        return c
    }

    private init(url: URL) {
        let d = try! Data(contentsOf: url)
        (n, frames, pos, back, crease) = d.withUnsafeBytes { raw in
            let n = Int(raw.load(fromByteOffset: 4, as: UInt32.self))
            let total = Int(raw.load(fromByteOffset: 8, as: UInt32.self))
            let nv = n * n
            var p = [SIMD4<Float>](), b = [Float]()
            p.reserveCapacity(nv * total); b.reserveCapacity(nv * total)
            for i in 0..<nv * total {
                let o = 12 + i * 8
                func f(_ k: Int) -> Float { Float(raw.load(fromByteOffset: o + k, as: Int16.self)) / 32767 }
                p.append(SIMD4(f(0), f(2), f(4), Float(raw[o + 6]) / 255))
                b.append(Float(raw[o + 7]) / 255)
            }
            let c = (0..<nv).map { Float(raw[12 + nv * total * 8 + $0]) / 255 }
            return (n, total - 1, p, b, c)
        }
    }
}

/// Everything that decides the shape of one sheet of paper.
struct PaperPose {
    var variant = 0
    var crumple: Float = 0          // 0 flat … 1 ball
    var relief: Float = 0           // 0 fresh … 1 unfolded after being a ball
    var reliefBelow: Float?         // while smoothing: relief below the hand
    var wipe: Float = 0             // hand position, 0 top … 1 bottom
    var curl: Float = 1             // how much the lower right corner bends up
    var lift: Float = 0             // the lower edge coming off the desk
}

@inline(__always) func smooth(_ a: Float, _ b: Float, _ x: Float) -> Float {
    let t = min(1, max(0, (x - a) / (b - a))); return t * t * (3 - 2 * t)
}

struct PaperMesh {
    var pos: [SIMD4<Float>]
    var aux: [SIMD4<Float>]

    init(_ s: PaperPose) {
        let clip = CrumpleClip.variant(s.variant), n = clip.n, nv = n * n
        var p = [SIMD4<Float>](repeating: .zero, count: nv), a = [SIMD4<Float>](repeating: .zero, count: nv)
        // the corner bends around a cylinder, so the paper keeps its size
        let dir = simd_normalize(SIMD2<Float>(0.42, 0.9))
        let r: Float = 0.21 / max(s.curl, 0.02), start = simd_dot(SIMD2(0.5, 0.5), dir) - 0.23
        let liftR: Float = 0.9 / max(s.lift, 0.001)
        let f = min(max(s.crumple, 0), 1) * Float(clip.frames - 1)
        let f0 = min(Int(f), clip.frames - 1), f1 = min(f0 + 1, clip.frames - 1), ft = f - Float(f0)
        let w = smooth(0, s.relief > 0 ? 0.62 : 0.22, s.crumple)
        let seed = Float(s.variant) * 2.3 + 0.7
        func wave(_ x: Float, _ y: Float, _ o: Float) -> Float {
            (sin(x * 6.1 + y * 3.4 + o) + sin(y * 9.3 - x * 5.2 + o * 1.9) + 0.6 * sin(x * 19 + y * 13 + o * 3.1) + 0.4 * sin(y * 31 - x * 23 + o)) / 1.8
        }
        clip.pos.withUnsafeBufferPointer { src in
            for j in 0..<n {
                let v = Float(j) / Float(n - 1)
                let rel = s.reliefBelow.map { s.relief + ($0 - s.relief) * smooth(-0.12, 0.12, v - s.wipe) } ?? s.relief
                for i in 0..<n {
                    let k = j * n + i
                    let x = Float(i) / Float(n - 1) - 0.5, y = v - 0.5
                    var q = SIMD3<Float>(x, y, 0)
                    if s.lift > 0.001 {
                        let d = v - 0.16
                        if d > 0 { q.y = -0.34 + liftR * sin(d / liftR); q.z += liftR * (1 - cos(d / liftR)) }
                    }
                    let d = x * dir.x + y * dir.y - start
                    if d > 0 {
                        let along = r * sin(d / r) - d
                        q.x += dir.x * along; q.y += dir.y * along; q.z += r * (1 - cos(d / r))
                    }
                    var ao: Float = 1, aoB: Float = 1
                    if rel > 0 {
                        let e = src[clip.reliefStart + k]
                        q += SIMD3(e.x - x, e.y - y, e.z) * rel
                        // a sheet that was a ball never lies quite flat, nor keeps straight edges
                        let g = SIMD3<Float>(wave(x, y, seed), wave(y, x, seed + 4), wave(x * 0.8, y * 0.8, seed + 8))
                        q += SIMD3(g.x * 0.0075 - x * 0.018, g.y * 0.0075 - y * 0.018, 0.018 * (g.z + 0.6)) * rel
                        ao = 1 + (e.w - 1) * rel; aoB = 1 + (clip.back[clip.reliefStart + k] - 1) * rel
                    }
                    if w > 0 {
                        let A = src[f0 * nv + k], B = src[f1 * nv + k], m = A + (B - A) * ft
                        q += (SIMD3(m.x, m.y, m.z) - q) * w
                        ao += (m.w - ao) * w
                        let b0 = clip.back[f0 * nv + k], b1 = clip.back[f1 * nv + k]
                        aoB += (b0 + (b1 - b0) * ft - aoB) * w
                    }
                    p[k] = SIMD4(q, ao)
                    let worn = max(rel, smooth(0.05, 0.5, s.crumple))
                    a[k] = SIMD4(aoB, clip.crease[k] * worn, worn, w)
                }
            }
        }
        pos = p; aux = a
    }
}

/// One frame to draw. Coordinates are points with y pointing down.
struct PaperScene {
    var pose = PaperPose()
    var color = SIMD3<Float>(0.96, 0.87, 0.29)
    var center = SIMD2<Float>(0, 0)
    var side: Float = 190
    var rotation = simd_quatf(angle: 0, axis: SIMD3(0, 0, 1))
    var height: Float = 0           // above the desk, moves and softens the shadow
    var shadow: Float = 1
    var clipY: Float = 1e9
    var ink: MTLTexture?
}

private struct Uniforms {
    var rot: simd_float4x4
    var paper, view, sheet, misc, light, shadow, shadowAlpha: SIMD4<Float>
}

final class PaperRenderer {
    static let shared = PaperRenderer()
    let device = MTLCreateSystemDefaultDevice()!
    let queue: MTLCommandQueue
    private let paper, quad, mask: MTLRenderPipelineState
    private let depth, noDepth: MTLDepthStencilState
    private var indices: [Int: (MTLBuffer, Int)] = [:]
    private let blank: MTLTexture
    private var blurs: [Int: MPSImageGaussianBlur] = [:]
    private var shadowTextures: [[MTLTexture]] = []
    private let shadowPixels = 384

    private init() {
        let device = self.device
        queue = device.makeCommandQueue()!
        // compiled at launch, so building needs no separate Metal toolchain
        let source = try! String(contentsOf: Bundle.main.url(forResource: "Shaders", withExtension: "txt")!, encoding: .utf8)
        let lib = try! device.makeLibrary(source: source, options: nil)
        func pipe(_ v: String, _ f: String, _ fmt: MTLPixelFormat, samples: Int, blend: Bool) -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = lib.makeFunction(name: v); d.fragmentFunction = lib.makeFunction(name: f)
            d.colorAttachments[0].pixelFormat = fmt; d.rasterSampleCount = samples
            if samples > 1 { d.depthAttachmentPixelFormat = .depth32Float }
            if blend {
                let c = d.colorAttachments[0]!
                c.isBlendingEnabled = true
                c.sourceRGBBlendFactor = .one; c.sourceAlphaBlendFactor = .one
                c.destinationRGBBlendFactor = .oneMinusSourceAlpha; c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            }
            return try! device.makeRenderPipelineState(descriptor: d)
        }
        paper = pipe("paperVertex", "paperFragment", .bgra8Unorm, samples: 4, blend: true)
        quad = pipe("shadowQuadVertex", "shadowQuadFragment", .bgra8Unorm, samples: 4, blend: true)
        mask = pipe("shadowVertex", "shadowFragment", .r8Unorm, samples: 1, blend: false)
        let dd = MTLDepthStencilDescriptor(); dd.depthCompareFunction = .less; dd.isDepthWriteEnabled = true
        depth = device.makeDepthStencilState(descriptor: dd)!
        noDepth = device.makeDepthStencilState(descriptor: MTLDepthStencilDescriptor())!
        let t = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1, height: 1, mipmapped: false)
        blank = device.makeTexture(descriptor: t)!
        blank.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: [UInt8](repeating: 0, count: 4), bytesPerRow: 4)
    }

    private func indexBuffer(_ n: Int) -> (MTLBuffer, Int) {
        if let b = indices[n] { return b }
        var v = [UInt32]()
        for j in 0..<n - 1 { for i in 0..<n - 1 {
            let p = UInt32(j * n + i), q = p + 1, r = p + UInt32(n), s = r + 1
            v += (i + j) & 1 == 1 ? [p, q, r, q, s, r] : [p, q, s, p, s, r]
        } }
        let b = (device.makeBuffer(bytes: v, length: v.count * 4)!, v.count)
        indices[n] = b
        return b
    }

    private func blur(_ sigma: Float) -> MPSImageGaussianBlur {
        let k = max(1, Int((sigma * 2).rounded()))
        if let b = blurs[k] { return b }
        let b = MPSImageGaussianBlur(device: device, sigma: Float(k) / 2); b.edgeMode = .zero
        blurs[k] = b
        return b
    }

    private func texture(_ w: Int, _ h: Int, _ f: MTLPixelFormat, samples: Int = 1, usage: MTLTextureUsage, memoryless: Bool = false) -> MTLTexture {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: w, height: h, mipmapped: false)
        d.usage = usage; d.storageMode = memoryless ? .memoryless : .private
        if samples > 1 { d.textureType = .type2DMultisample; d.sampleCount = samples }
        return device.makeTexture(descriptor: d)!
    }

    private var msaa: [String: (MTLTexture, MTLTexture)] = [:]

    func encode(_ scenes: [PaperScene], size: CGSize, into target: MTLTexture, _ cmd: MTLCommandBuffer) {
        let key = "\(target.width)x\(target.height)"
        if msaa[key] == nil {
            if msaa.count > 4 { msaa.removeAll() }
            msaa[key] = (texture(target.width, target.height, .bgra8Unorm, samples: 4, usage: .renderTarget, memoryless: true),
                         texture(target.width, target.height, .depth32Float, samples: 4, usage: .renderTarget, memoryless: true))
        }
        let (ms, dt) = msaa[key]!
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = ms; pass.colorAttachments[0].resolveTexture = target
        pass.colorAttachments[0].loadAction = .clear; pass.colorAttachments[0].storeAction = .multisampleResolve
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.depthAttachment.texture = dt; pass.depthAttachment.loadAction = .clear; pass.depthAttachment.clearDepth = 1
        pass.depthAttachment.storeAction = .dontCare
        guard !scenes.isEmpty else { cmd.makeRenderCommandEncoder(descriptor: pass)!.endEncoding(); return }

        scenes.forEach { _ = CrumpleClip.variant($0.pose.variant) }
        var meshes = [PaperMesh?](repeating: nil, count: scenes.count)
        meshes.withUnsafeMutableBufferPointer { m in
            nonisolated(unsafe) let out = m
            if scenes.count == 1 { out[0] = PaperMesh(scenes[0].pose) }
            else { DispatchQueue.concurrentPerform(iterations: scenes.count) { out[$0] = PaperMesh(scenes[$0].pose) } }
        }
        let ready = scenes.indices.map { prepare(scenes[$0], meshes[$0]!, $0, size: size, cmd) }

        let e = cmd.makeRenderCommandEncoder(descriptor: pass)!
        for (i, r) in ready.enumerated() {
            // later sheets lie on top of earlier ones: each gets its own slice of depth
            let d = 1 / Double(ready.count), z = 1 - Double(i + 1) * d
            e.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(target.width), height: Double(target.height), znear: z, zfar: z + d))
            var u = r.uniforms
            e.setVertexBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 2)
            e.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 2)
            e.setRenderPipelineState(quad); e.setDepthStencilState(noDepth)
            e.setFragmentTexture(shadowTextures[i][1], index: 0); e.setFragmentTexture(shadowTextures[i][2], index: 1)
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            e.setRenderPipelineState(paper); e.setDepthStencilState(depth)
            e.setVertexBuffer(r.pos, offset: 0, index: 0); e.setVertexBuffer(r.aux, offset: 0, index: 1)
            e.setFragmentTexture(scenes[i].ink ?? blank, index: 0)
            e.drawIndexedPrimitives(type: .triangle, indexCount: r.count, indexType: .uint32, indexBuffer: r.indices, indexBufferOffset: 0)
        }
        e.endEncoding()
    }

    private struct Ready { var uniforms: Uniforms; var pos, aux, indices: MTLBuffer; var count: Int }

    /// Uploads one sheet and draws its soft shadow.
    private func prepare(_ s: PaperScene, _ mesh: PaperMesh, _ slot: Int, size: CGSize, _ cmd: MTLCommandBuffer) -> Ready {
        let n = CrumpleClip.variant(s.pose.variant).n
        let pb = device.makeBuffer(bytes: mesh.pos, length: mesh.pos.count * 16)!
        let ab = device.makeBuffer(bytes: mesh.aux, length: mesh.aux.count * 16)!
        let light = SIMD3<Float>(-0.36, -0.62, 0.95)
        let sigmaTight = 2.2 + s.height * 0.06, sigmaWide = 6 + s.height * 0.16
        let ext = s.side * 0.78 + sigmaWide * 3
        let off = SIMD2(-light.x, -light.y) / light.z * 0.75 * s.height + SIMD2(0, 1.2)
        let fade = s.shadow / (1 + s.height / 70)
        var u = Uniforms(
            rot: simd_float4x4(s.rotation),
            paper: SIMD4(s.color, 1),
            view: SIMD4(Float(size.width), Float(size.height), s.center.x, s.center.y),
            sheet: SIMD4(s.side, 1.15, 1, Float(n)),
            misc: SIMD4(s.clipY, Float(s.pose.variant) * 37, 0, 0),
            light: SIMD4(light, 0),
            shadow: SIMD4(off.x, off.y, ext, s.height),
            shadowAlpha: SIMD4(0.30 * fade, 0.24 * fade, 0, 0))
        let (ib, ic) = indexBuffer(n)

        // shadow silhouette, blurred twice: contact shadow and ambient shadow
        while shadowTextures.count <= slot { shadowTextures.append((0..<3).map { _ in texture(shadowPixels, shadowPixels, .r8Unorm, usage: [.renderTarget, .shaderRead, .shaderWrite]) }) }
        let shadowTextures = shadowTextures[slot]
        let sp = MTLRenderPassDescriptor()
        sp.colorAttachments[0].texture = shadowTextures[0]; sp.colorAttachments[0].loadAction = .clear; sp.colorAttachments[0].storeAction = .store
        let se = cmd.makeRenderCommandEncoder(descriptor: sp)!
        se.setRenderPipelineState(mask); se.setVertexBuffer(pb, offset: 0, index: 0)
        se.setVertexBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 2)
        se.drawIndexedPrimitives(type: .triangle, indexCount: ic, indexType: .uint32, indexBuffer: ib, indexBufferOffset: 0)
        se.endEncoding()
        let ppp = Float(shadowPixels) / (2 * ext)
        blur(sigmaTight * ppp).encode(commandBuffer: cmd, sourceTexture: shadowTextures[0], destinationTexture: shadowTextures[1])
        blur(sigmaWide * ppp).encode(commandBuffer: cmd, sourceTexture: shadowTextures[0], destinationTexture: shadowTextures[2])

        return Ready(uniforms: u, pos: pb, aux: ab, indices: ib, count: ic)
    }

    func draw(_ scenes: [PaperScene], on layer: CAMetalLayer, points: CGSize, wait: Bool = false) {
        guard let d = layer.nextDrawable(), let cmd = queue.makeCommandBuffer() else { return }
        encode(scenes, size: points, into: d.texture, cmd)
        cmd.present(d); cmd.commit()
        if wait { cmd.waitUntilScheduled() }
    }

    func image(_ scene: PaperScene, points: CGSize, scale: CGFloat) -> CGImage {
        let w = Int(points.width * scale), h = Int(points.height * scale)
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        d.usage = .renderTarget; d.storageMode = .shared
        let t = device.makeTexture(descriptor: d)!, cmd = queue.makeCommandBuffer()!
        encode([scene], size: points, into: t, cmd); cmd.commit(); cmd.waitUntilCompleted()
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: Self.space, bitmapInfo: Self.bgra)!
        t.getBytes(ctx.data!, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        return ctx.makeImage()!
    }

    static let space = CGColorSpace(name: CGColorSpace.sRGB)!
    static let bgra = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

    /// Uploads a bitmap with mip levels, so writing stays crisp at any size.
    func upload(_ ctx: CGContext) -> MTLTexture {
        let w = ctx.width, h = ctx.height
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: true)
        d.usage = [.shaderRead, .renderTarget]
        let t = device.makeTexture(descriptor: d)!
        t.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: ctx.data!, bytesPerRow: ctx.bytesPerRow)
        let cmd = queue.makeCommandBuffer()!, b = cmd.makeBlitCommandEncoder()!
        b.generateMipmaps(for: t); b.endEncoding(); cmd.commit()
        return t
    }

    static func layer(scale: CGFloat) -> CAMetalLayer {
        let l = CAMetalLayer()
        l.device = shared.device; l.pixelFormat = .bgra8Unorm; l.isOpaque = false; l.framebufferOnly = true
        l.colorspace = space; l.contentsScale = scale
        l.actions = ["bounds": NSNull(), "position": NSNull(), "contents": NSNull(), "hidden": NSNull()]
        return l
    }
}
