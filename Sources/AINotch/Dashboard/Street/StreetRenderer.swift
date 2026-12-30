import Foundation
import Metal
import QuartzCore

/// A picture as a list of parts with their numbers in one row. It is kept and refilled, so a frame allocates nothing.
struct StreetPicture {
    enum Part: Int, CaseIterable {
        case sky, quay, wall, window, misc, body, arms, prop
        var shader: String {
            switch self {
            case .sky: "streetSky"; case .quay: "streetQuay"; case .wall: "streetWall"; case .window: "streetWindow"; case .misc: "streetMisc"
            case .body: "studioCrewBody"; case .arms: "studioCrewArms"; case .prop: "studioProp"
            }
        }
    }
    struct Box: Equatable { var x: Double, y: Double, w: Double, h: Double }
    fileprivate struct Draw { var part: Part; var rect: SIMD4<Float>; var from: Int, count: Int, common: Int; var clip: Box? }
    /// How many rows of four `Com` has in the shaders.
    private static let row = 62

    fileprivate var commons: [SIMD4<Float>] = []
    fileprivate var numbers: [SIMD4<Float>] = []
    fileprivate var draws: [Draw] = []
    /// What every part shares, and the lights as they are for the parts that follow.
    private var base = [SIMD4<Float>](repeating: .zero, count: row)
    var clip: Box?
    var isEmpty: Bool { draws.isEmpty }
    private(set) var scale = 2.0, isDay = false

    mutating func begin(width: Double, height: Double, scale: Double, sky: StreetSky, water: Double) {
        commons.removeAll(keepingCapacity: true); numbers.removeAll(keepingCapacity: true); draws.removeAll(keepingCapacity: true)
        clip = nil
        self.scale = scale
        isDay = sky.day > 0.5
        base[0] = SIMD4(0, 0, Float(scale), 1)
        base[1] = SIMD4(Float(width * scale), Float(height * scale), 0, 0)
        base[2] = SIMD4(0, 1e6, 1e6, 1)
        base[7] = SIMD4(Float(water), Float(sky.day), 0, 0)
        base[8] = Self.color(sky.a); base[9] = Self.color(sky.b); base[10] = Self.color(sky.sea)
    }
    private static func color(_ c: SIMD3<Double>, _ w: Double = 0) -> SIMD4<Float> { SIMD4(SIMD3<Float>(c), Float(w)) }

    /// The lights of the parts that follow: x, y, reach, kind (0 a lamp with a shade, 1 a lantern).
    mutating func lights(_ all: [(at: SIMD4<Double>, color: SIMD3<Double>)], ambient: SIMD3<Double>) {
        let n = min(all.count, 14)
        base[3] = SIMD4(0, Float(n), 0, 0)
        base[5] = Self.color(ambient)
        for i in 0..<n { base[17 + i] = SIMD4<Float>(all[i].at); base[31 + i] = Self.color(all[i].color) }
        commons.append(contentsOf: base)
    }

    private mutating func add(_ part: Part, _ x: Double, _ y: Double, _ w: Double, _ h: Double, _ count: Int) {
        draws.append(Draw(part: part, rect: SIMD4(Float(x), Float(y), Float(w), Float(h)), from: numbers.count - count, count: count, common: commons.count / Self.row - 1, clip: clip))
    }
    mutating func put(_ part: Part, _ x: Double, _ y: Double, _ w: Double, _ h: Double, _ rows: SIMD4<Double>...) {
        for r in rows { numbers.append(SIMD4<Float>(r)) }
        add(part, x, y, w, h, rows.count)
    }
    mutating func put(_ part: Part, _ x: Double, _ y: Double, _ w: Double, _ h: Double, crew: StudioCrew) {
        withUnsafeBytes(of: crew) { numbers.append(contentsOf: $0.bindMemory(to: SIMD4<Float>.self)) }
        add(part, x, y, w, h, MemoryLayout<StudioCrew>.stride / 16)
    }
    /// The quay takes its pools of light as two rows of the same length.
    static let pools = 24
    mutating func quay(_ x: Double, _ y: Double, _ w: Double, _ h: Double, end: Double, _ pools: [(at: SIMD3<Double>, color: SIMD3<Double>)]) {
        let n = min(pools.count, Self.pools)
        numbers.append(SIMD4(Float(y), Float(end), Float(n), 0))
        for i in 0..<Self.pools { numbers.append(i < n ? Self.color(pools[i].at) : SIMD4(0, 1, 0, 0)) }
        for i in 0..<Self.pools { numbers.append(i < n ? Self.color(pools[i].color) : .zero) }
        add(.quay, x, y, w, h, 1 + 2 * Self.pools)
    }
    /// The light of a word piece or a page over it is not drawn: what lies in this box stays as it is.
    static func box(_ b: Box, scale: Double, width: Int, height: Int) -> MTLScissorRect? {
        let x0 = max(0, Int((b.x * scale).rounded(.down))), y0 = max(0, Int((b.y * scale).rounded(.down)))
        let x1 = min(width, Int(((b.x + b.w) * scale).rounded(.up))), y1 = min(height, Int(((b.y + b.h) * scale).rounded(.up)))
        return x1 > x0 && y1 > y0 ? MTLScissorRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0) : nil
    }
}

/// The colours of the air: the night, or the day's haze.
struct StreetSky: Equatable {
    var a: SIMD3<Double>, b: SIMD3<Double>, sea: SIMD3<Double>, day: Double
    static let night = StreetSky(a: SIMD3(0.0030, 0.0052, 0.0125), b: SIMD3(0.0105, 0.0215, 0.0375), sea: SIMD3(0.0032, 0.0078, 0.0145), day: 0)
    static let day = StreetSky(a: SIMD3(0.42, 0.56, 0.68), b: SIMD3(0.84, 0.82, 0.76), sea: SIMD3(0.24, 0.36, 0.42), day: 1)
}

/// Draws the street with the studio's device and queue. The street itself is kept as a picture and drawn again only when
/// something on it changed; the few who move are drawn over it in every frame.
@MainActor final class StreetRenderer {
    private let studio: StudioRenderer
    private let pipelines: [MTLRenderPipelineState]
    private let copy: MTLRenderPipelineState
    private var kept: MTLTexture?

    private static var ready: StreetRenderer?
    private static var waiting: [(StreetRenderer?) -> Void] = []
    private static var isStarted = false
    /// Nil until the shaders are made, and on a Mac without a graphics processor.
    static var shared: StreetRenderer? { ready }

    /// Makes the shaders away from the main thread; `done` runs on it.
    static func prepare(_ done: @escaping (StreetRenderer?) -> Void) {
        if let ready { done(ready); return }
        waiting.append(done)
        guard !isStarted else { return }
        isStarted = true
        StudioRenderer.prepare {
            guard let studio = StudioRenderer.shared else { finish(nil); return }
            let device = studio.device
            DispatchQueue.global(qos: .userInitiated).async {
                let made = Result { try Self.make(device) }
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        switch made {
                        case .success(let p): finish(StreetRenderer(studio, p))
                        case .failure(let e): noteBuildLog("street: no shaders: \(e)"); finish(nil)
                        }
                    }
                }
            }
        }
    }
    /// The renderer at once, for pictures and self-checks. It makes the shaders on this thread when they are not there yet.
    static func now() -> StreetRenderer? {
        if let ready { return ready }
        do {
            let studio = try StudioRenderer.shared ?? StudioRenderer()
            finish(StreetRenderer(studio, try make(studio.device)))
        } catch { noteBuildLog("street: no shaders: \(error)") }
        return ready
    }
    private static func finish(_ r: StreetRenderer?) {
        guard ready == nil else { waiting = []; return }
        ready = r
        isStarted = r != nil
        let all = waiting
        waiting = []
        for w in all { w(r) }
    }

    private init(_ studio: StudioRenderer, _ p: [MTLRenderPipelineState]) {
        self.studio = studio
        pipelines = Array(p.dropLast())
        copy = p[p.count - 1]
    }

    nonisolated private static func make(_ device: MTLDevice) throws -> [MTLRenderPipelineState] {
        let library = try device.makeLibrary(source: StreetShaders.source, options: nil)
        return try (StreetPicture.Part.allCases.map(\.shader) + ["streetKept"]).map { name in
            let d = MTLRenderPipelineDescriptor()
            d.label = name
            d.vertexFunction = library.makeFunction(name: "studioVertex")
            d.fragmentFunction = library.makeFunction(name: name)
            let target = d.colorAttachments[0]!
            target.pixelFormat = .bgra8Unorm
            // Colours leave the shaders multiplied by their cover already.
            target.isBlendingEnabled = name != "streetKept"
            target.sourceRGBBlendFactor = .one
            target.sourceAlphaBlendFactor = .one
            target.destinationRGBBlendFactor = .oneMinusSourceAlpha
            target.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            return try device.makeRenderPipelineState(descriptor: d)
        }
    }

    /// A second one with the same shaders and a kept picture of its own: Today stays behind the other pages, and a page with
    /// a moving band must not replace what Today has kept.
    func another() -> StreetRenderer { StreetRenderer(studio, pipelines + [copy]) }

    func makeLayer() -> CAMetalLayer {
        let layer = studio.makeLayer()
        layer.isOpaque = true
        return layer
    }

    private func texture(_ width: Int, _ height: Int) -> MTLTexture? {
        if let kept, kept.width == width, kept.height == height { return kept }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = .private
        kept = studio.device.makeTexture(descriptor: d)
        return kept
    }
    /// The kept street is gone: a new size, or the window went away.
    func forget() { kept = nil }

    private func encode(_ picture: StreetPicture, to texture: MTLTexture, over under: MTLTexture?, in buffer: MTLCommandBuffer, isClear: Bool = false) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = under == nil ? .clear : .dontCare
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: isClear ? 0 : 1)
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        let whole = MTLScissorRect(x: 0, y: 0, width: texture.width, height: texture.height), row = 62 * 16
        if let under {
            var common = [SIMD4<Float>](repeating: .zero, count: 62)
            common[0] = SIMD4(0, 0, 1, 1); common[1] = SIMD4(Float(texture.width), Float(texture.height), 0, 0)
            var place: [SIMD4<Float>] = [SIMD4(0, 0, Float(texture.width), Float(texture.height)), SIMD4(0, 0, 1e6, 1e6), .zero]
            encoder.setRenderPipelineState(copy)
            encoder.setVertexBytes(&common, length: row, index: 0)
            encoder.setVertexBytes(&place, length: 48, index: 1)
            encoder.setFragmentTexture(under, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        var part: StreetPicture.Part?, common = -1, clip: StreetPicture.Box?
        picture.commons.withUnsafeBytes { commons in
            picture.numbers.withUnsafeBytes { numbers in
                for d in picture.draws {
                    if d.clip != clip {
                        clip = d.clip
                        guard let box = d.clip.map({ StreetPicture.box($0, scale: picture.scale, width: texture.width, height: texture.height) }) ?? whole else { clip = .init(x: -1, y: -1, w: 0, h: 0); continue }
                        encoder.setScissorRect(box)
                    }
                    if d.part != part { part = d.part; encoder.setRenderPipelineState(pipelines[d.part.rawValue]) }
                    if d.common != common {
                        common = d.common
                        encoder.setVertexBytes(commons.baseAddress! + common * row, length: row, index: 0)
                        encoder.setFragmentBytes(commons.baseAddress! + common * row, length: row, index: 0)
                    }
                    var place = (d.rect, SIMD4<Float>(0, 0, 1e6, 1e6), SIMD4<Float>.zero)
                    encoder.setVertexBytes(&place, length: 48, index: 1)
                    encoder.setFragmentBytes(&place, length: 48, index: 1)
                    encoder.setFragmentBytes(numbers.baseAddress! + d.from * 16, length: d.count * 16, index: 2)
                    encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
                }
            }
        }
        encoder.endEncoding()
    }

    /// One frame. `street` is nil when the kept one is still true. Returns false when no picture came out.
    func draw(street: StreetPicture?, movers: StreetPicture, in layer: CAMetalLayer, gauge: StudioGauge? = nil) -> Bool {
        let w = Int(layer.drawableSize.width), h = Int(layer.drawableSize.height)
        guard w > 0, h > 0, kept != nil && kept?.width == w && kept?.height == h || street != nil, let under = texture(w, h),
              let drawable = layer.nextDrawable(), let buffer = studio.queue.makeCommandBuffer() else { return false }
        if let street { encode(street, to: under, over: nil, in: buffer) }
        encode(movers, to: drawable.texture, over: under, in: buffer)
        if let gauge {
            buffer.addCompletedHandler { gauge.gpu.add($0.gpuEndTime - $0.gpuStartTime) }
            drawable.addPresentedHandler { gauge.shown.add($0.presentedTime) }
        }
        buffer.commit()
        buffer.waitUntilScheduled()
        drawable.present()
        return true
    }
    var hasKept: Bool { kept != nil }

    /// The same without a screen, for pictures and self-checks. Seconds are the graphics processor's.
    /// `isClear`: what no part covers stays clear.
    func image(street: StreetPicture, movers: StreetPicture? = nil, width: Int, height: Int, isClear: Bool = false) -> (image: CGImage, seconds: Double)? {
        guard width > 0, height > 0, let out = target(width, height, .shared), let buffer = studio.queue.makeCommandBuffer() else { return nil }
        if let movers {
            guard let under = target(width, height, .private) else { return nil }
            encode(street, to: under, over: nil, in: buffer)
            encode(movers, to: out, over: under, in: buffer)
        } else { encode(street, to: out, over: nil, in: buffer, isClear: isClear) }
        buffer.commit()
        let from = CACurrentMediaTime()
        buffer.waitUntilCompleted()
        DashTurns.waited += CACurrentMediaTime() - from
        guard buffer.status == .completed, let image = Self.read(out, isClear: isClear) else { return nil }
        return (image, buffer.gpuEndTime - buffer.gpuStartTime)
    }

    /// The same without waiting for it: the graphics processor draws while the main thread goes on, `done` has the picture.
    func imageLater(street: StreetPicture, width: Int, height: Int, isClear: Bool = false, done: @escaping @MainActor (CGImage?) -> Void) {
        guard width > 0, height > 0, let out = target(width, height, .shared), let buffer = studio.queue.makeCommandBuffer() else { return done(nil) }
        encode(street, to: out, over: nil, in: buffer, isClear: isClear)
        buffer.addCompletedHandler { made in
            let image = made.status == .completed ? Self.read(out, isClear: isClear) : nil
            DispatchQueue.main.async { MainActor.assumeIsolated { done(image) } }
        }
        buffer.commit()
    }

    private func target(_ width: Int, _ height: Int, _ mode: MTLStorageMode) -> MTLTexture? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = mode
        return studio.device.makeTexture(descriptor: d)
    }
    nonisolated private static func read(_ out: MTLTexture, isClear: Bool) -> CGImage? {
        let width = out.width, height = out.height
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                                   bitmapInfo: (isClear ? CGImageAlphaInfo.premultipliedFirst : .noneSkipFirst).rawValue | CGBitmapInfo.byteOrder32Little.rawValue), let data = context.data else { return nil }
        out.getBytes(data, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        return context.makeImage()
    }
}
