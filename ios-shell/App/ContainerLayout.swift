import Foundation

/// App-container directory layout.
///
/// Everything the runtime needs lives under Application Support so it is
/// backed up sensibly and survives app updates; user-visible exports go to
/// Documents (Files app sharing is enabled in Info.plist).
///
///   Application Support/
///     Game/        imported dump (code/content/meta or extracted .wua)
///     Saves/       in-game saves (plain saves first; states gated, see docs)
///     Config/      runtime + shell settings
///     Cache/       shader/pipeline caches — safe to drop under memory pressure
///     Work/        runtime working directory (captures/debug output)
///   Documents/
///     Exports/     save backups the user can copy out via Files
enum ContainerLayout {
    static var applicationSupport: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }

    static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    static var gameDirectory: URL { applicationSupport.appendingPathComponent("Game") }
    static var savesDirectory: URL { applicationSupport.appendingPathComponent("Saves") }
    static var configDirectory: URL { applicationSupport.appendingPathComponent("Config") }
    static var cacheDirectory: URL { applicationSupport.appendingPathComponent("Cache") }
    static var workDirectory: URL { applicationSupport.appendingPathComponent("Work") }
    static var exportsDirectory: URL { documents.appendingPathComponent("Exports") }

    static let allDirectories: [URL] = [
        gameDirectory, savesDirectory, configDirectory, cacheDirectory, workDirectory,
        exportsDirectory,
    ]

    /// Creates the layout if needed. Safe to call on every launch.
    static func ensureDirectories() throws {
        for dir in allDirectories {
            try FileManager.default.createDirectory(
                at: dir, withIntermediateDirectories: true, attributes: nil)
        }
    }

    /// True once a dump has been staged into the container.
    static var hasStagedDump: Bool {
        let rpx = gameDirectory.appendingPathComponent("code/main.rpx")
        let wua = gameDirectory.appendingPathComponent("game.wua")
        return FileManager.default.fileExists(atPath: rpx.path)
            || FileManager.default.fileExists(atPath: wua.path)
    }

    /// True when Game/ holds an extracted dump (code/main.rpx), which is
    /// what ps_ios_start's game_dir expects.
    static var hasExtractedGame: Bool {
        let rpx = gameDirectory.appendingPathComponent("code/main.rpx")
        return FileManager.default.fileExists(atPath: rpx.path)
    }

    /// Staged .wua archive inside Game/, if one was imported.
    static var stagedWuaURL: URL {
        gameDirectory.appendingPathComponent("game.wua")
    }

    /// True when a .wua is staged but not yet extracted; launch then
    /// extracts it in place first (ps_ios_extract_wua).
    static var hasStagedWua: Bool {
        FileManager.default.fileExists(atPath: stagedWuaURL.path)
    }

    /// Drops rebuildable caches (memory-pressure response; see GameSession).
    static func purgeCaches() {
        try? FileManager.default.removeItem(at: cacheDirectory)
        try? FileManager.default.createDirectory(
            at: cacheDirectory, withIntermediateDirectories: true, attributes: nil)
    }
}
