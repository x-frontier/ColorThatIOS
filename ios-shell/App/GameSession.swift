import Foundation
import SwiftUI
import UIKit

/// Session state + lifecycle for the shell.
///
/// Owns: dump import/validation, container layout, pause/resume on
/// backgrounding, and the memory-pressure response. The statically linked
/// Paint Splash runtime plugs into launch()/pause() in Phase 3; until then
/// the placeholder Metal surface stands in for it.
///
/// Memory: target device is a 4 GB iPhone 13. Assume jetsam is close: drop
/// caches on memory warning, never hold the whole dump in RAM, and keep
/// save states gated by measured headroom (docs/IOS_TARGET.md).
@MainActor
final class GameSession: ObservableObject {
    enum State: Equatable {
        case noDumpImported
        case importing(progress: Double)
        case readyToLaunch
        case running
        case paused
        case failed(message: String)
    }

    @Published private(set) var state: State = .noDumpImported
    @Published private(set) var dumpInfo: GameDumpInfo?
    @Published private(set) var lastMemoryWarning: Date?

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
        // TODO(Phase 3): start/resume the statically linked runtime here.
        state = .running
    }

    func pause() {
        guard state == .running else { return }
        // TODO(Phase 3): pause GPU submission and guest threads cleanly.
        state = .paused
    }

    /// scenePhase hook from the App scene. Backgrounding pauses before iOS
    /// suspends us; foregrounding resumes only if we were running.
    func handleScenePhase(_ phase: ScenePhase) {
        switch phase {
        case .background, .inactive:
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

    /// Memory-pressure response: drop rebuildable caches first. With the
    /// runtime linked (Phase 3) it also drops shader/pipeline caches here
    /// rather than letting jetsam kill the app on the 4 GB device.
    func handleMemoryWarning() {
        lastMemoryWarning = Date()
        ContainerLayout.purgeCaches()
    }
}
