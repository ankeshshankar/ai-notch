import BoardCore
import Darwin
import Foundation

/// A four-finger tap on the trackpad, through the private MultitouchSupport framework (loaded with
/// dlopen; nothing links it). Fails silently: if the framework or a symbol is missing, or there is
/// no trackpad, the board still opens with its keyboard shortcut. The callback runs on a private
/// thread; it feeds BoardCore's TapDetector, which only accepts a quick tap (never a system
/// four-finger swipe or pinch), and a tap is handed to the main thread.
final class Multitouch: @unchecked Sendable {
    static let shared = Multitouch()
    static let enabledKey = "board.fourFingerTap"
    static var isEnabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }

    private typealias Callback = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Void
    private typealias CreateList = @convention(c) () -> Unmanaged<CFArray>?
    private typealias Register = @convention(c) (UnsafeMutableRawPointer, Callback) -> Void
    private typealias Start = @convention(c) (UnsafeMutableRawPointer, Int32) -> Void
    private typealias Stop = @convention(c) (UnsafeMutableRawPointer) -> Void

    private let lock = NSLock()
    private var detector = TapDetector()
    private var devices: [UnsafeMutableRawPointer] = []
    private var stop: Stop?
    private var onTap: (@Sendable () -> Void)?
    /// Whether the framework loaded and a device started (for Setup's line).
    private(set) var isRunning = false

    func start(onTap: @escaping @Sendable () -> Void) {
        guard !isRunning, Self.isEnabled else { return }
        self.onTap = onTap
        guard let lib = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_LAZY),
              let create = dlsym(lib, "MTDeviceCreateList"), let register = dlsym(lib, "MTRegisterContactFrameCallback"),
              let start = dlsym(lib, "MTDeviceStart"), let stop = dlsym(lib, "MTDeviceStop"),
              let list = unsafeBitCast(create, to: CreateList.self)()?.takeRetainedValue() else { return }
        self.stop = unsafeBitCast(stop, to: Stop.self)
        let register_ = unsafeBitCast(register, to: Register.self), start_ = unsafeBitCast(start, to: Start.self)
        for index in 0..<CFArrayGetCount(list) {
            guard let device = CFArrayGetValueAtIndex(list, index) else { continue }
            let pointer = UnsafeMutableRawPointer(mutating: device)
            register_(pointer, { _, touches, count, timestamp, _ in Multitouch.shared.frame(touches, Int(count), timestamp) })
            start_(pointer, 0)
            devices.append(pointer)
        }
        isRunning = !devices.isEmpty
    }

    func shutdown() {
        guard isRunning, let stop else { return }
        for device in devices { stop(device) }
        devices = []
        isRunning = false
    }

    /// `MTTouch` is 96 bytes: identifier at 16, state at 20 (3 = making contact, 4 = touching), the
    /// pad position (0...1) at 32 and 36.
    private func frame(_ touches: UnsafeMutableRawPointer?, _ count: Int, _ timestamp: Double) {
        var points: [TouchPoint] = []
        if let touches {
            for index in 0..<max(0, min(count, 16)) {
                let base = touches + index * 96
                let state = base.load(fromByteOffset: 20, as: Int32.self)
                guard state == 3 || state == 4 else { continue }
                points.append(TouchPoint(id: Int(base.load(fromByteOffset: 16, as: Int32.self)),
                                         x: Double(base.load(fromByteOffset: 32, as: Float.self)),
                                         y: Double(base.load(fromByteOffset: 36, as: Float.self))))
            }
        }
        lock.lock()
        let tapped = detector.feed(TouchFrame(time: timestamp, points: points))
        lock.unlock()
        if tapped, let onTap { DispatchQueue.main.async { onTap() } }
    }
}
