import CoreGraphics
import Darwin
import Foundation

/// Swift side of the ps_ios_* C bridge (runtime/src/ios/ios_bridge.h in
/// patches/paintsplash/0001-ios-runtime-target.patch).
///
/// The shell must keep building and running standalone (shell-check CI,
/// shell-only IPA) where the Paint Splash runtime archive is NOT linked,
/// so the bridge symbols are resolved with dlsym(RTLD_DEFAULT) instead of
/// direct references: a direct reference would fail the standalone link.
/// In the finale build the runtime is statically linked into the app and
/// the same lookups find the real symbols.
///
/// Finale link requirement (not yet wired): because nothing references
/// ps_ios_* strongly, the finale link must force-keep them
/// (e.g. `-u _ps_ios_start -u _ps_ios_extract_wua` plus the rest, or an
/// exported-symbols list),
/// otherwise dead-stripping can drop the bridge and isAvailable stays
/// false in a build that should have the runtime.
///
/// Threading mirrors the C header: callbacks may arrive on any runtime
/// thread and are hopped to the main queue here before invoking the
/// handlers GameSession registers. Callback strings/patterns are copied
/// before the hop; the C pointers are only valid during the call.
/// Handler box for ps_ios_extract_wua progress (C callback user ptr).
private final class ExtractProgressBox {
    let handler: (Double) -> Void
    init(_ handler: @escaping (Double) -> Void) { self.handler = handler }
}

/// Threading: the bridge is called from the main actor (lifecycle,
/// input, surface) and from a detached task (blocking .wua extraction);
/// C callbacks arrive on runtime threads and hop to the main queue
/// before touching handlers. Handler vars are set once by GameSession
/// before start() and only read on the main queue afterwards;
/// callbacksStorage is written in start() before the runtime thread
/// exists. That contract is why @unchecked Sendable is sound here —
/// raw swiftc typechecks in Swift 6 language mode, where a static
/// singleton of a non-Sendable class is an error.
final class RuntimeBridge: @unchecked Sendable {
    static let shared = RuntimeBridge()

    // MARK: - C types (mirror ios_bridge.h exactly)

    /// Mirror of `PsIosCallbacks`: user pointer + five C function
    /// pointers, in header order. Optional @convention(c) function types
    /// are pointer-sized with nil == NULL, matching the C layout.
    struct PsIosCallbacks {
        var user: UnsafeMutableRawPointer?
        var log: (@convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?) -> Void)?
        var rumble: (@convention(c) (UnsafeMutableRawPointer?, UnsafePointer<UInt8>?, Int32) -> Void)?
        var openManual: (@convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?) -> Void)?
        var micListening: (@convention(c) (UnsafeMutableRawPointer?, Int32) -> Void)?
        var fatal: (@convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?) -> Void)?
    }

    // The callbacks pointer is UnsafeRawPointer, not
    // UnsafePointer<PsIosCallbacks>: a Swift struct is not
    // Objective-C/C representable, so naming it in a @convention(c)
    // signature is a compile error ("not representable in
    // Objective-C"). The layout passed is still PsIosCallbacks,
    // which mirrors the C struct field for field.
    private typealias StartFn = @convention(c) (
        UnsafePointer<CChar>?, UnsafePointer<CChar>?, UnsafePointer<CChar>?,
        UnsafePointer<CChar>?, UnsafeRawPointer?) -> Int32
    private typealias StartedFn = @convention(c) () -> Int32
    private typealias SetSurfaceFn = @convention(c) (UnsafeMutableRawPointer?, Int32, Int32) -> Void
    private typealias SetLayoutFn = @convention(c) (
        Float, Float, Float, Float, Float, Float, Float, Float, Int32, Int32) -> Void
    private typealias SetPadFn = @convention(c) (UInt32, Float, Float, Float, Float) -> Void
    private typealias SetTouchFn = @convention(c) (Int32, Float, Float) -> Void
    private typealias SetPausedFn = @convention(c) (Int32) -> Void
    private typealias VoidFn = @convention(c) () -> Void
    private typealias WritesPendingFn = @convention(c) () -> Int32
    private typealias SetResolutionScaleFn = @convention(c) (Float) -> Void
    /// Mirror of `PsIosProgressFn`: done/total archive bytes scanned;
    /// return nonzero to continue extraction.
    typealias ProgressFn = @convention(c) (UnsafeMutableRawPointer?, UInt64, UInt64) -> Int32
    private typealias ExtractWuaFn = @convention(c) (
        UnsafePointer<CChar>?, UnsafePointer<CChar>?, ProgressFn?,
        UnsafeMutableRawPointer?, UnsafeMutablePointer<CChar>?, Int32) -> Int32

    /// RTLD_DEFAULT on Darwin is (void *)-2: search the main program and
    /// everything already loaded into it (the statically linked runtime
    /// in the finale build).
    private static func resolve<T>(_ name: String, as type: T.Type) -> T? {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else {
            return nil
        }
        return unsafeBitCast(symbol, to: T.self)
    }

    private let startFn = RuntimeBridge.resolve("ps_ios_start", as: StartFn.self)
    private let startedFn = RuntimeBridge.resolve("ps_ios_started", as: StartedFn.self)
    private let setSurfaceFn = RuntimeBridge.resolve("ps_ios_set_surface", as: SetSurfaceFn.self)
    private let setLayoutFn = RuntimeBridge.resolve("ps_ios_set_layout", as: SetLayoutFn.self)
    private let setPadFn = RuntimeBridge.resolve("ps_ios_set_pad", as: SetPadFn.self)
    private let setTouchFn = RuntimeBridge.resolve("ps_ios_set_touch", as: SetTouchFn.self)
    private let setPausedFn = RuntimeBridge.resolve("ps_ios_set_paused", as: SetPausedFn.self)
    private let memoryWarningFn = RuntimeBridge.resolve("ps_ios_memory_warning", as: VoidFn.self)
    private let saveOnLeaveFn = RuntimeBridge.resolve("ps_ios_save_on_leave", as: VoidFn.self)
    private let writesPendingFn = RuntimeBridge.resolve("ps_ios_writes_pending", as: WritesPendingFn.self)
    private let setResolutionScaleFn = RuntimeBridge.resolve(
        "ps_ios_set_resolution_scale", as: SetResolutionScaleFn.self)
    private let extractWuaFn = RuntimeBridge.resolve(
        "ps_ios_extract_wua", as: ExtractWuaFn.self)

    /// True when the runtime archive is linked into this build.
    var isAvailable: Bool { startFn != nil }

    /// True when this build can extract a staged .wua on-device
    /// (ps_ios_extract_wua linked; false in shell-only builds).
    var canExtractWua: Bool { extractWuaFn != nil }

    /// True once ps_ios_start has booted the runtime (once per process).
    var isStarted: Bool { startedFn?() == 1 }

    // MARK: - Callback handlers (set by GameSession before start)

    var onLog: ((String) -> Void)?
    /// GamePad rumble pattern: `bits` 1/120 s steps, LSB first; bits == 0 stops.
    var onRumble: ((_ pattern: [UInt8], _ bits: Int) -> Void)?
    var onOpenManual: ((String) -> Void)?
    var onMicListening: ((Bool) -> Void)?
    var onFatal: ((String) -> Void)?

    /// Kept alive for the process lifetime: the runtime holds a copy of
    /// the struct, but `user` points back at this bridge.
    private var callbacksStorage = PsIosCallbacks()

    private init() {}

    // MARK: - Bridge calls (all no-ops when the runtime is not linked)

    /// Boots the runtime once per process. Returns the C result
    /// (0 started, 1 already started, -1 invalid arguments), or nil when
    /// the runtime is not linked into this build.
    func start(gameDir: URL, saveDir: URL, cacheDir: URL, workDir: URL) -> Int32? {
        guard let startFn else { return nil }
        callbacksStorage = PsIosCallbacks(
            user: Unmanaged.passUnretained(self).toOpaque(),
            log: { user, line in
                RuntimeBridge.from(user)?.dispatchLog(line.map { String(cString: $0) } ?? "")
            },
            rumble: { user, pattern, bits in
                let count = bits > 0 ? Int(bits) : 0
                let bytes: [UInt8] = if count > 0, let pattern {
                    Array(UnsafeBufferPointer(start: pattern, count: (count + 7) / 8))
                } else {
                    []
                }
                RuntimeBridge.from(user)?.dispatchRumble(bytes, bits: count)
            },
            openManual: { user, link in
                RuntimeBridge.from(user)?.dispatchOpenManual(link.map { String(cString: $0) } ?? "")
            },
            micListening: { user, on in
                RuntimeBridge.from(user)?.dispatchMicListening(on != 0)
            },
            fatal: { user, message in
                RuntimeBridge.from(user)?.dispatchFatal(message.map { String(cString: $0) } ?? "")
            })
        return gameDir.path.withCString { game in
            saveDir.path.withCString { save in
                cacheDir.path.withCString { cache in
                    workDir.path.withCString { work in
                        withUnsafePointer(to: &callbacksStorage) { callbacks in
                            startFn(game, save, cache, work, UnsafeRawPointer(callbacks))
                        }
                    }
                }
            }
        }
    }

    /// Extracts a staged .wua into `gameDir` (code/content/meta tree)
    /// via ps_ios_extract_wua. Blocking and slow (GBs, SHA-256 verify):
    /// call off the main thread. `progress` receives 0...1 on the
    /// calling thread. Returns nil on success, else an error message
    /// (including "runtime not linked" in shell-only builds, where the
    /// symbol is absent and this never touches the filesystem).
    /// An interrupted extraction resumes from the bridge checkpoint.
    func extractWua(
        wua: URL, gameDir: URL, progress: @escaping (Double) -> Void
    ) -> String? {
        guard let extractWuaFn else {
            return "Runtime not linked in this shell-only build; "
                + ".wua extraction needs the finale build."
        }
        // C callbacks cannot capture; hand the handler over via `user`.
        let box = ExtractProgressBox(progress)
        var errBuf = [CChar](repeating: 0, count: 512)
        let result = wua.path.withCString { wuaPath in
            gameDir.path.withCString { gamePath in
                errBuf.withUnsafeMutableBufferPointer { err in
                    extractWuaFn(
                        wuaPath, gamePath,
                        { user, done, total in
                            if let user, total > 0 {
                                Unmanaged<ExtractProgressBox>.fromOpaque(user)
                                    .takeUnretainedValue()
                                    .handler(Double(done) / Double(total))
                            }
                            return 1
                        },
                        Unmanaged.passUnretained(box).toOpaque(),
                        err.baseAddress, Int32(err.count))
                }
            }
        }
        if result == 0 { return nil }
        let message = errBuf.withUnsafeBufferPointer {
            $0.baseAddress.map { String(cString: $0) } ?? ""
        }
        return message.isEmpty
            ? ".wua extraction failed (code \(result))."
            : message
    }

    /// Hands the renderer its CAMetalLayer (nil clears the surface).
    /// The shell keeps owning the layer; per the C contract this returns
    /// once the renderer no longer uses the previous surface, so callers
    /// should only call it when the surface/size actually changes.
    func setSurface(_ layer: UnsafeMutableRawPointer?, widthPx: Int, heightPx: Int) {
        setSurfaceFn?(layer, Int32(clamping: widthPx), Int32(clamping: heightPx))
    }

    /// TV/GamePad image rects in surface pixels. A zero-sized TV rect
    /// letterboxes to the whole surface; tvW < 0 hides the TV picture.
    func setLayout(
        tv: CGRect, drc: CGRect, drcVisible: Bool, offTV: Bool
    ) {
        setLayoutFn?(
            Float(tv.origin.x), Float(tv.origin.y), Float(tv.width), Float(tv.height),
            Float(drc.origin.x), Float(drc.origin.y), Float(drc.width), Float(drc.height),
            drcVisible ? 1 : 0, offTV ? 1 : 0)
    }

    /// Merged GamePad state. `buttons` are VPAD bits (runtime/src/input.h);
    /// sticks -1...1, +y = up (GameController already reports +y up).
    func setPad(buttons: UInt32, leftStick: (x: Float, y: Float), rightStick: (x: Float, y: Float)) {
        setPadFn?(buttons, leftStick.x, leftStick.y, rightStick.x, rightStick.y)
    }

    /// Touch on the GamePad picture, 0...1 from top-left.
    func setTouch(down: Bool, x: Float, y: Float) {
        setTouchFn?(down ? 1 : 0, x, y)
    }

    func setPaused(_ paused: Bool) {
        setPausedFn?(paused ? 1 : 0)
    }

    func memoryWarning() {
        memoryWarningFn?()
    }

    func saveOnLeave() {
        saveOnLeaveFn?()
    }

    /// Save-state writes taken but not yet on disk; 0 when not linked.
    var writesPending: Int {
        Int(writesPendingFn?() ?? 0)
    }

    /// Rendering resolution scale (1.0 = native), from the next frame.
    func setResolutionScale(_ scale: Float) {
        setResolutionScaleFn?(scale)
    }

    // MARK: - Callback dispatch (runtime thread -> main queue)

    private static func from(_ user: UnsafeMutableRawPointer?) -> RuntimeBridge? {
        guard let user else { return nil }
        return Unmanaged<RuntimeBridge>.fromOpaque(user).takeUnretainedValue()
    }

    private func dispatchLog(_ line: String) {
        DispatchQueue.main.async { [weak self] in self?.onLog?(line) }
    }

    private func dispatchRumble(_ pattern: [UInt8], bits: Int) {
        DispatchQueue.main.async { [weak self] in self?.onRumble?(pattern, bits) }
    }

    private func dispatchOpenManual(_ link: String) {
        DispatchQueue.main.async { [weak self] in self?.onOpenManual?(link) }
    }

    private func dispatchMicListening(_ on: Bool) {
        DispatchQueue.main.async { [weak self] in self?.onMicListening?(on) }
    }

    private func dispatchFatal(_ message: String) {
        DispatchQueue.main.async { [weak self] in self?.onFatal?(message) }
    }
}
