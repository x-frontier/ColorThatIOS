import AVFoundation
import Foundation
import SwiftUI
import UIKit

/// Session state + lifecycle for the shell.
///
/// Owns: dump import/validation, container layout, pause/resume on
/// backgrounding, and the memory-pressure response. The statically linked
/// Paint Splash runtime is driven through RuntimeBridge (ps_ios_*);
/// in shell-only builds the bridge is unavailable and launch() reports
/// that instead of pretending to run.
///
/// Memory: target device is a 4 GB iPhone 13. Assume jetsam is close: drop
/// caches on memory warning, never hold the whole dump in RAM, and keep
/// save states gated by measured headroom (docs/IOS_TARGET.md).
@MainActor
final class GameSession: ObservableObject {
    enum State: Equatable {
        case noDumpImported
        case importing(progress: Double)
        case extracting(progress: Double)
        case readyToLaunch
        case running
        case paused
        case failed(message: String)
    }

    @Published private(set) var state: State = .noDumpImported
    @Published private(set) var dumpInfo: GameDumpInfo?
    @Published private(set) var lastMemoryWarning: Date?
    /// Electronic-manual link the game opened (bridge callback); the
    /// shell presents it and pauses, per the bridge contract.
    @Published var manualURL: URL?
    /// Game is listening to the GamePad microphone (bridge callback).
    /// Capture itself is not wired yet; this drives UI state only.
    @Published private(set) var micListening = false
    /// Last runtime log line (bridge callback), for the status card.
    @Published private(set) var lastRuntimeLog: String?

    /// Rendering resolution scale (1.0 = native; <=720p target on the
    /// 4 GB device is tuned via this, docs/IOS_TARGET.md).
    @Published var resolutionScale: Float = 1.0 {
        didSet { RuntimeBridge.shared.setResolutionScale(resolutionScale) }
    }

    /// Set by ContentView so rumble callbacks reach the controller.
    weak var controllerManager: ControllerManager?

    private var memoryWarningObserver: NSObjectProtocol?
    private var wasRunningBeforeBackground = false

    init() {
        try? ContainerLayout.ensureDirectories()
        if ContainerLayout.hasStagedDump {
            state = .readyToLaunch
        } else if let url = DumpBookmarkStore.resolve() {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            if case .success(let info) = GameDumpValidator.validate(url: url) {
                dumpInfo = info
            }
        }

        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.handleMemoryWarning() }
        }
        registerBridgeCallbacks()
    }

    /// Bridge callbacks arrive on the main queue (RuntimeBridge hops);
    /// hop to the main actor for session state.
    private func registerBridgeCallbacks() {
        let bridge = RuntimeBridge.shared
        bridge.onLog = { [weak self] line in
            Task { @MainActor in self?.lastRuntimeLog = line }
        }
        bridge.onRumble = { [weak self] pattern, bits in
            Task { @MainActor in
                self?.controllerManager?.playRumble(pattern: pattern, bits: bits)
            }
        }
        bridge.onOpenManual = { [weak self] link in
            Task { @MainActor in
                guard let self else { return }
                if self.state == .running { self.pause() }
                self.manualURL = URL(string: link)
            }
        }
        bridge.onMicListening = { [weak self] on in
            Task { @MainActor in self?.micListening = on }
        }
        bridge.onFatal = { [weak self] message in
            Task { @MainActor in self?.state = .failed(message: message) }
        }
    }

    deinit {
        if let memoryWarningObserver {
            NotificationCenter.default.removeObserver(memoryWarningObserver)
        }
    }

    // MARK: - Dump import

    /// Validates the picked folder/.wua, bookmarks it, and copies it into
    /// the app container (Game/) so the runtime has a stable path that does
    /// not depend on security-scoped access staying alive.
    func importDump(from url: URL) {
        state = .importing(progress: 0)
        Task {
            let result = await Self.stageDump(from: url)
            switch result {
            case .success(let info):
                dumpInfo = info
                DumpBookmarkStore.save(url: url)
                state = .readyToLaunch
            case .failure(let error):
                state = .failed(message: error.localizedDescription)
            }
        }
    }

    /// File work off the main actor: a dump is several GB; copying must not
    /// block the UI. Progress is coarse until Phase 2 wires a
    /// byte-counting copy.
    private nonisolated static func stageDump(
        from url: URL
    ) async -> Result<GameDumpInfo, Error> {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        let info: GameDumpInfo
        switch GameDumpValidator.validate(url: url) {
        case .success(let validated): info = validated
        case .failure(let error): return .failure(error)
        }

        do {
            try ContainerLayout.ensureDirectories()
            let fm = FileManager.default
            let gameDir = ContainerLayout.gameDirectory
            if fm.fileExists(atPath: gameDir.path) {
                try fm.removeItem(at: gameDir)
            }
            try fm.createDirectory(at: gameDir, withIntermediateDirectories: true)

            switch info.kind {
            case .folder:
                for sub in ["code", "content", "meta"] {
                    try fm.copyItem(
                        at: url.appendingPathComponent(sub),
                        to: gameDir.appendingPathComponent(sub))
                }
            case .wuaArchive:
                try fm.copyItem(
                    at: url,
                    to: gameDir.appendingPathComponent("game.wua"))
            }
            return .success(info)
        } catch {
            return .failure(error)
        }
    }

    // MARK: - Lifecycle

    func launch() {
        guard state == .readyToLaunch || state == .paused else { return }
        let bridge = RuntimeBridge.shared
        guard bridge.isAvailable else {
            state = .failed(
                message: "Runtime not linked in this shell-only build. "
                    + "The finale build links the Paint Splash runtime.")
            return
        }
        configureAudioSession()
        if bridge.isStarted {
            // ps_ios_start is once per process; relaunch just unpauses.
            bridge.setPaused(false)
            state = .running
            return
        }
        guard ContainerLayout.hasExtractedGame else {
            // Staged .wua but no extracted tree: extract in place
            // (resumable, SHA-256 verified by disc::Archive), then launch.
            if ContainerLayout.hasStagedWua {
                extractStagedWuaThenLaunch()
            } else {
                state = .failed(
                    message: "No extracted dump (code/content/meta) and no "
                        + "staged .wua found. Import your dump first.")
            }
            return
        }
        startRuntime()
    }

    /// Extracts Game/game.wua into Game/ off the main actor with
    /// progress, verifies code/main.rpx, then boots the runtime.
    /// Shell-only builds have no ps_ios_extract_wua (dlsym guard in
    /// RuntimeBridge) and report that instead of pretending.
    private func extractStagedWuaThenLaunch() {
        let bridge = RuntimeBridge.shared
        guard bridge.canExtractWua else {
            state = .failed(
                message: "Only a staged .wua was found and this shell-only "
                    + "build cannot extract it. The finale build extracts "
                    + "on-device, or import an extracted folder dump.")
            return
        }
        try? ContainerLayout.ensureDirectories()
        state = .extracting(progress: 0)
        // Progress crosses from the detached extraction task to the main
        // actor through an AsyncStream: a @Sendable closure capturing
        // this @MainActor session is a Swift 6 language-mode error.
        let (progressStream, progressContinuation) =
            AsyncStream<Double>.makeStream()
        Task {
            for await fraction in progressStream {
                guard case .extracting = state else { break }
                state = .extracting(progress: fraction)
            }
        }
        Task {
            let error = await Self.extractStagedWua { fraction in
                progressContinuation.yield(fraction)
            }
            progressContinuation.finish()
            if let error {
                state = .failed(message: error)
            } else if ContainerLayout.hasExtractedGame {
                startRuntime()
            } else {
                state = .failed(
                    message: "Extraction finished but code/main.rpx is missing.")
            }
        }
    }

    /// Blocking bridge extraction on a utility queue; returns nil on
    /// success or the bridge error message.
    private nonisolated static func extractStagedWua(
        onProgress: @escaping @Sendable (Double) -> Void
    ) async -> String? {
        await Task.detached(priority: .utility) {
            RuntimeBridge.shared.extractWua(
                wua: ContainerLayout.stagedWuaURL,
                gameDir: ContainerLayout.gameDirectory,
                progress: onProgress)
        }.value
    }

    private func startRuntime() {
        let bridge = RuntimeBridge.shared
        try? ContainerLayout.ensureDirectories()
        switch bridge.start(
            gameDir: ContainerLayout.gameDirectory,
            saveDir: ContainerLayout.savesDirectory,
            cacheDir: ContainerLayout.cacheDirectory,
            workDir: ContainerLayout.workDirectory)
        {
        case .some(0), .some(1):
            bridge.setResolutionScale(resolutionScale)
            bridge.setPaused(false)
            state = .running
        default:
            state = .failed(message: "Runtime failed to start (invalid container paths).")
        }
    }

    func pause() {
        guard state == .running else { return }
        RuntimeBridge.shared.setPaused(true)
        state = .paused
    }

    /// SDL is audio-only on iOS and opens its device inside the runtime;
    /// the shell owns the AVAudioSession category. Playback (not ambient)
    /// so game audio ignores the silent switch, matching other ports.
    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default)
        try? session.setActive(true)
    }

    /// scenePhase hook from the App scene. Backgrounding pauses before iOS
    /// suspends us and takes the last-session save; foregrounding resumes
    /// only if we were running. Inactive (e.g. manual sheet, app switcher
    /// peek) pauses without the save.
    func handleScenePhase(_ phase: ScenePhase) {
        switch phase {
        case .background:
            wasRunningBeforeBackground = (state == .running)
            if state == .running { pause() }
            RuntimeBridge.shared.saveOnLeave()
        case .inactive:
            wasRunningBeforeBackground = (state == .running)
            if state == .running { pause() }
        case .active:
            if wasRunningBeforeBackground, state == .paused {
                launch()
            }
            wasRunningBeforeBackground = false
        @unknown default:
            break
        }
    }

    /// Memory-pressure response: with the runtime linked it drops
    /// rebuildable renderer caches (ps_ios_memory_warning); the shell
    /// must not delete the cache directory under a running runtime.
    /// Shell-only builds purge the directory as before.
    func handleMemoryWarning() {
        lastMemoryWarning = Date()
        if RuntimeBridge.shared.isStarted {
            RuntimeBridge.shared.memoryWarning()
        } else {
            ContainerLayout.purgeCaches()
        }
    }

    // MARK: - Input forwarding

    /// Merged controller state -> ps_ios_set_pad (VPAD bits).
    func forwardPad(_ snapshot: ControllerManager.Snapshot) {
        RuntimeBridge.shared.setPad(
            buttons: snapshot.vpadButtons,
            leftStick: (snapshot.leftStick.x, snapshot.leftStick.y),
            rightStick: (snapshot.rightStick.x, snapshot.rightStick.y))
    }

    /// Touch-strip state -> ps_ios_set_touch (0...1, top-left origin).
    func forwardTouch(_ touch: GamePadTouch) {
        RuntimeBridge.shared.setTouch(
            down: touch.isDown, x: Float(touch.x), y: Float(touch.y))
    }
}
