import Foundation
import Metal
import QuartzCore
import simd

/// One of the crew as the shader reads it: `Crew` in StudioShaders.
struct StudioCrew {
    var c0, c1, c2, c3, c4, c5, c6, paw, tool, body, shade, glow, amb, arm: SIMD4<Float>
}

/// A picture as a list of parts, filled in by StudioEngine and drawn by StudioRenderer. It is kept and refilled, so a
/// frame allocates nothing.
struct StudioFrame {
    enum Thing: Float { case shadow, black, glow, lantern, board, counter, parcel, reel, edge, line }
    fileprivate enum Kind { case room, bench, body(Int), arms(Int), prop(Int) }
    /// `Draw` in the shaders.
    fileprivate struct Place { var rect, rev, clip: SIMD4<Float> }
    /// `Prop` in the shaders.
    fileprivate struct Prop { var kind, a, b, color, more: SIMD4<Float> }

    /// The light that opens the room has gone past everything.
    static let free = SIMD4<Float>(0, 0, 1e6, 1e6)

    /// `Com` in the shaders, as one row of numbers.
    fileprivate(set) var common = [SIMD4<Float>](repeating: .zero, count: 62)
    fileprivate var draws: [(kind: Kind, place: Place)] = []
    fileprivate var crews: [StudioCrew] = []
    fileprivate var props: [Prop] = []
    private(set) var lightCount = 0
    /// The parts that stand still, kept as pictures.
    fileprivate let still = StudioStill()
    /// The light that opens the room is not past everything yet.
    fileprivate var isOpening = true
    /// The lamps: x on screen, how far it hangs, lit, there.
    var lamps = [SIMD4<Float>](repeating: .zero, count: 8)
    /// Who stands where, for the shadow under them.
    var shadows = [SIMD4<Float>](repeating: .zero, count: 9)

    /// Where each group starts in the row.
    private enum At { static let lights = 17, colors = 31, lamps = 45, shadows = 53 }

    mutating func begin() {
        draws.removeAll(keepingCapacity: true)
        crews.removeAll(keepingCapacity: true)
        props.removeAll(keepingCapacity: true)
        lightCount = 0
        for i in shadows.indices { shadows[i] = .zero }
        isOpening = false
    }
    /// The notch is closed: nothing is kept.
    func forget() { still.forget() }

    /// `kind` 0 is a lamp with a shade, 1 a lantern.
    mutating func light(_ x: Double, _ y: Double, _ reach: Double, _ kind: Double, _ color: SIMD3<Double>) {
        guard lightCount < 14 else { return }
        common[At.lights + lightCount] = SIMD4(Float(x), Float(y), Float(reach), Float(kind))
        common[At.colors + lightCount] = SIMD4(SIMD3<Float>(color), 0)
        lightCount += 1
    }

    mutating func common(org: SIMD4<Float>, view: SIMD4<Float>, panel: SIMD4<Float>, flare: Double, railHalf: Double, room: Double, cam: SIMD4<Float>, ambient: SIMD3<Double>, window: SIMD3<Double>,
                         rail: SIMD4<Float>, sky: StudioSky, stars: Double, beam: SIMD4<Float>, beamColor: SIMD3<Double>, boat: SIMD4<Float>, face: Double) {
        func c(_ x: SIMD3<Double>, _ w: Double = 0) -> SIMD4<Float> { SIMD4(SIMD3<Float>(x), Float(w)) }
        let head: [SIMD4<Float>] = [org, view, panel, SIMD4(Float(flare), Float(lightCount), Float(railHalf), Float(room)), cam, c(ambient), c(window), rail,
                                    c(sky.a), c(sky.b), c(sky.sea, stars), SIMD4<Float>(sky.orb), c(sky.orbColor), beam, c(beamColor), boat, SIMD4(Float(face), 0, 0, 0)]
        for i in head.indices { common[i] = head[i] }
        for i in lamps.indices { common[At.lamps + i] = lamps[i] }
    }

    /// A picture of one thing by itself, with no room around it.
    mutating func alone(org: SIMD4<Float>, view: SIMD4<Float>) {
        for i in common.indices { common[i] = .zero }
        common[0] = org
        common[1] = view
        common[2] = SIMD4(0, 1e5, 1e5, 1)
    }
    mutating func room(_ rect: SIMD4<Float>, _ rev: SIMD4<Float>) { isOpening = rev != Self.free; draws.append((.room, Place(rect: rect, rev: rev, clip: .one))) }
    mutating func bench(_ rect: SIMD4<Float>, _ rev: SIMD4<Float>) { draws.append((.bench, Place(rect: rect, rev: rev, clip: .one))) }
    mutating func crew(arms: Bool, _ rect: SIMD4<Float>, _ rev: SIMD4<Float>, _ crew: StudioCrew) {
        crews.append(crew)
        draws.append((arms ? .arms(crews.count - 1) : .body(crews.count - 1), Place(rect: rect, rev: rev, clip: .one)))
    }
    mutating func prop(_ thing: Thing, _ rect: SIMD4<Float>, _ rev: SIMD4<Float>, _ isClipped: Bool, _ a: SIMD4<Double>, _ b: SIMD4<Double>, _ color: SIMD3<Double>, _ more: SIMD3<Double>) {
        props.append(Prop(kind: SIMD4(thing.rawValue, 0, 0, 0), a: SIMD4<Float>(a), b: SIMD4<Float>(b), color: SIMD4(SIMD3<Float>(color), 0), more: SIMD4(SIMD3<Float>(more), 0)))
        draws.append((.prop(props.count - 1), Place(rect: rect, rev: rev, clip: isClipped ? .one : .zero)))
    }
    /// The window with its frame and sill, in points.
    fileprivate var window: SIMD4<Float> {
        let cam = common[4]
        return SIMD4(-71 * cam.x, (53 - cam.w) * cam.y + cam.z, 142 * cam.x, 83.5 * cam.y)
    }
    fileprivate mutating func finish() { for i in shadows.indices { common[At.shadows + i] = shadows[i] } }
}

/// The wall, the bench and the board cost most of a frame and seldom change. Once they stand still they are drawn into
/// pictures of their own, and a frame takes those; only the window is drawn again, for its light goes round. While
/// anything moves them they are drawn as always.
private final class StudioStill {
    struct Part { var draws: Range<Int>, texture: MTLTexture, at: SIMD2<Int> }
    /// What the pictures were made of, and the frame before this one.
    private var made: [SIMD4<Float>] = [], before: [SIMD4<Float>] = [], now: [SIMD4<Float>] = []
    private var calm = 0
    var parts: [Part] = []

    func forget() { parts = []; made = []; before = []; calm = 0 }

    /// Which draws may be kept: runs of neighbours, so what lies between them stays between them.
    static func runs(_ frame: borrowing StudioFrame) -> [Range<Int>] {
        var list: [Range<Int>] = []
        for (i, draw) in frame.draws.enumerated() {
            let which: Int? = switch draw.kind {
            case .room: 0
            case .bench: 1
            case .prop(let n):
                switch frame.props[n].kind.x {
                case StudioFrame.Thing.shadow.rawValue, StudioFrame.Thing.black.rawValue: 0
                case StudioFrame.Thing.board.rawValue: 2
                default: nil
                }
            default: nil
            }
            guard let which else { continue }
            if let last = list.last, last.upperBound == i, which != 1 { list[list.count - 1] = last.lowerBound..<(i + 1) } else { list.append(i..<(i + 1)) }
        }
        return list
    }

    enum Say { case draw, make, use }
    func say(_ frame: borrowing StudioFrame, _ runs: [Range<Int>]) -> Say {
        now.removeAll(keepingCapacity: true)
        for i in frame.common.indices {
            // The light that goes round and the boat show in the window alone.
            now.append(i == 13 ? .zero : i == 15 ? SIMD4(0, 0, 0, frame.common[i].w) : frame.common[i])
        }
        for run in runs {
            for draw in frame.draws[run] {
                now += [draw.place.rect, draw.place.clip]
                if case .prop(let n) = draw.kind { let p = frame.props[n]; now += [p.kind, p.a, p.b, p.color, p.more] }
            }
        }
        calm = !frame.isOpening && Self.near(now, before, 0.3) ? calm + 1 : 0
        swap(&before, &now)
        if frame.isOpening { return .draw }
        if !parts.isEmpty, Self.near(before, made, 1) { return .use }
        guard calm >= 3 else { return .draw }
        made = before
        return .make
    }
    /// The same but for less than can be seen: a hundredth of a point, a hundredth of a light.
    private static func near(_ a: [SIMD4<Float>], _ b: [SIMD4<Float>], _ share: Float) -> Bool {
        guard a.count == b.count else { return false }
        for i in a.indices {
            let room = simd_min(SIMD4<Float>(repeating: 0.01), 0.0002 + 0.012 * simd_abs(b[i])) * share
            if any(simd_abs(a[i] - b[i]) .> room) { return false }
        }
        return true
    }
}

/// The only part that talks to Metal. The shaders are compiled once, on a queue of their own, as soon as the app is up:
/// the first opening never waits for them.
final class StudioRenderer: @unchecked Sendable {
    let device: MTLDevice
    let queue: MTLCommandQueue
    private let room, bench, body, arms, prop, kept: MTLRenderPipelineState

    /// Set on the main thread once the shaders are ready; nil until then, and for good where there is no Metal.
    @MainActor private(set) static var shared: StudioRenderer?
    @MainActor private(set) static var failure: String?
    /// There is no Metal here: words on black, without the room.
    @MainActor static var isMissing: Bool { failure != nil }
    @MainActor private static var isAsked = false

    /// Compiles in the background; `done` runs on the main thread, at once when it is ready already.
    @MainActor static func prepare(_ done: (@MainActor () -> Void)? = nil) {
        if shared != nil || failure != nil { done?(); return }
        if let done { waiting.append(done) }
        guard !isAsked else { return }
        isAsked = true
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try StudioRenderer() }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    switch result {
                    case .success(let made): shared = made
                    case .failure(let error): failure = "\(error)"; noteBuildLog("studio: no Metal room: \(error)")
                    }
                    for done in waiting { done() }
                    waiting = []
                }
            }
        }
    }
    @MainActor private static var waiting: [@MainActor () -> Void] = []

    struct Unavailable: Error { var why: String }

    /// `--no-metal`: as on a Mac without it, for a check.
    static let isOff = CommandLine.arguments.contains("--no-metal")

    init() throws {
        guard !Self.isOff, let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { throw Unavailable(why: "no device") }
        self.device = device
        self.queue = queue
        let library = try device.makeLibrary(source: StudioShaders.source, options: nil)
        func pipeline(_ name: String) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.label = name
            d.vertexFunction = library.makeFunction(name: "studioVertex")
            d.fragmentFunction = library.makeFunction(name: name)
            // Colours leave the shaders multiplied by their cover already.
            let target = d.colorAttachments[0]!
            target.pixelFormat = .bgra8Unorm
            target.isBlendingEnabled = true
            target.sourceRGBBlendFactor = .one
            target.sourceAlphaBlendFactor = .one
            target.destinationRGBBlendFactor = .oneMinusSourceAlpha
            target.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            return try device.makeRenderPipelineState(descriptor: d)
        }
        room = try pipeline("studioRoom")
        bench = try pipeline("studioBench")
        body = try pipeline("studioCrewBody")
        arms = try pipeline("studioCrewArms")
        prop = try pipeline("studioProp")
        kept = try pipeline("studioKept")
    }

    /// A layer to draw into, set up so a frame and the words on it reach the screen together.
    func makeLayer() -> CAMetalLayer {
        let layer = CAMetalLayer()
        layer.device = device
        layer.pixelFormat = .bgra8Unorm
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        layer.isOpaque = false
        layer.framebufferOnly = true
        layer.maximumDrawableCount = 3
        layer.allowsNextDrawableTimeout = true
        layer.presentsWithTransaction = true
        return layer
    }

    private func encode(_ frame: inout StudioFrame, into texture: MTLTexture, keeps: Bool) -> MTLCommandBuffer? {
        frame.finish()
        guard let buffer = queue.makeCommandBuffer() else { return nil }
        guard keeps else { return self.pass(frame, 0..<frame.draws.count, into: texture, [], buffer) ? buffer : nil }
        let runs = StudioStill.runs(frame), still = frame.still
        switch still.say(frame, runs) {
        case .draw: return pass(frame, 0..<frame.draws.count, into: texture, [], buffer) ? buffer : nil
        case .make: guard make(runs, of: frame, whole: texture, buffer) else { still.forget(); return nil }
        case .use: break
        }
        return pass(frame, 0..<frame.draws.count, into: texture, still.parts, buffer) ? buffer : nil
    }

    /// Draws each run into a picture as large as it needs.
    private func make(_ runs: [Range<Int>], of frame: StudioFrame, whole: MTLTexture, _ buffer: MTLCommandBuffer) -> Bool {
        let org = frame.common[0], limit = SIMD2(Float(whole.width), Float(whole.height)), had = frame.still.parts
        frame.still.parts = []
        for run in runs {
            var low = limit, high = SIMD2<Float>.zero
            for draw in frame.draws[run] {
                let from = (draw.place.rect.lowHalf + org.lowHalf) * org.z
                low = simd_min(low, from)
                high = simd_max(high, from + draw.place.rect.highHalf * org.z)
            }
            low = simd_max(.zero, floor(low))
            high = simd_min(limit, ceil(high))
            let width = Int(high.x - low.x), height = Int(high.y - low.y)
            guard width > 0, height > 0 else { continue }
            var texture = had.first { $0.texture.width == width && $0.texture.height == height && $0.draws == run }?.texture
            if texture == nil {
                let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
                d.usage = [.renderTarget, .shaderRead]
                d.storageMode = .private
                texture = device.makeTexture(descriptor: d)
            }
            guard let texture else { return false }
            var part = frame
            part.common[1] = SIMD4(Float(width), Float(height), low.x, low.y)
            guard pass(part, run, into: texture, [], buffer) else { return false }
            frame.still.parts.append(.init(draws: run, texture: texture, at: SIMD2(Int(low.x), Int(low.y))))
        }
        return true
    }

    private func pass(_ frame: borrowing StudioFrame, _ range: Range<Int>, into texture: MTLTexture, _ parts: [StudioStill.Part], _ buffer: MTLCommandBuffer) -> Bool {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return false }
        frame.common.withUnsafeBytes { raw in
            encoder.setVertexBytes(raw.baseAddress!, length: raw.count, index: 0)
            encoder.setFragmentBytes(raw.baseAddress!, length: raw.count, index: 0)
        }
        func quad(_ place: StudioFrame.Place) {
            withUnsafeBytes(of: place) {
                encoder.setVertexBytes($0.baseAddress!, length: $0.count, index: 1)
                encoder.setFragmentBytes($0.baseAddress!, length: $0.count, index: 1)
            }
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        var i = range.lowerBound
        while i < range.upperBound {
            if let part = parts.first(where: { $0.draws.lowerBound == i }) {
                encoder.setRenderPipelineState(kept)
                encoder.setFragmentTexture(part.texture, index: 0)
                let org = frame.common[0], at = SIMD2(Float(part.at.x), Float(part.at.y)), from = at / org.z - org.lowHalf, size = SIMD2(Float(part.texture.width), Float(part.texture.height)) / org.z
                quad(.init(rect: SIMD4(lowHalf: from, highHalf: size), rev: StudioFrame.free, clip: SIMD4(0, 0, at.x, at.y)))
                for draw in frame.draws[part.draws] { if case .room = draw.kind { encoder.setRenderPipelineState(room); quad(.init(rect: frame.window, rev: StudioFrame.free, clip: .one)) } }
                i = part.draws.upperBound
                continue
            }
            let draw = frame.draws[i]
            switch draw.kind {
            case .room: encoder.setRenderPipelineState(room)
            case .bench: encoder.setRenderPipelineState(bench)
            case .body(let i), .arms(let i):
                if case .body = draw.kind { encoder.setRenderPipelineState(body) } else { encoder.setRenderPipelineState(arms) }
                withUnsafeBytes(of: frame.crews[i]) { encoder.setFragmentBytes($0.baseAddress!, length: $0.count, index: 2) }
            case .prop(let i):
                encoder.setRenderPipelineState(prop)
                withUnsafeBytes(of: frame.props[i]) { encoder.setFragmentBytes($0.baseAddress!, length: $0.count, index: 2) }
            }
            quad(draw.place)
            i += 1
        }
        encoder.endEncoding()
        return true
    }

    var name: String { device.name }

    /// Draws into the layer inside the transaction that also moves the words. `gauge` gets the graphics processor's
    /// seconds and when the frame came on the screen (a bench uses it).
    @discardableResult
    func draw(_ frame: inout StudioFrame, in layer: CAMetalLayer, gauge: StudioGauge? = nil) -> Bool {
        guard let drawable = layer.nextDrawable(), let buffer = encode(&frame, into: drawable.texture, keeps: true) else { return false }
        if let gauge {
            buffer.addCompletedHandler { gauge.gpu.add($0.gpuEndTime - $0.gpuStartTime) }
            drawable.addPresentedHandler { gauge.shown.add($0.presentedTime) }
        }
        buffer.commit()
        buffer.waitUntilScheduled()
        drawable.present()
        return true
    }

    /// The same picture without a screen, as sRGB with its cover, for pictures and self-checks. Seconds are the graphics
    /// processor's.
    func image(_ frame: inout StudioFrame, width: Int, height: Int, keeps: Bool = false) -> (image: CGImage, seconds: Double)? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        d.usage = [.renderTarget]
        d.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: d), let buffer = encode(&frame, into: texture, keeps: keeps) else { return nil }
        buffer.commit()
        buffer.waitUntilCompleted()
        guard buffer.status == .completed, let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                                   bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), let data = context.data else { return nil }
        texture.getBytes(data, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        // Light without a body has no alpha, which only the screen itself can show. Here it covers as much as it shines.
        let pixels = data.assumingMemoryBound(to: UInt8.self)
        for i in stride(from: 0, to: width * height * 4, by: 4) { pixels[i + 3] = max(pixels[i], pixels[i + 1], pixels[i + 2], pixels[i + 3]) }
        guard let image = context.makeImage() else { return nil }
        return (image, buffer.gpuEndTime - buffer.gpuStartTime)
    }
}
