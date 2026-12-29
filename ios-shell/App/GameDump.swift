import Foundation

/// Model + validation for the user's own decrypted game dump.
///
/// Two accepted shapes (same as upstream Paint Splash):
///   - a folder containing `code/`, `content/`, `meta/` (Dumpling output), or
///   - a single decrypted `.wua` archive (validated by the runtime at
///     extraction time; the shell can only check the extension and size).
///
/// The shell's checks are advisory. The authoritative check is the SHA-256
/// of `code/main.rpx` against the accepted releases (USA v16, Japan v16,
/// Europe v0), which happens in the finale build on the Mac and again in
/// the runtime. Nothing here contains or downloads game data.
struct GameDumpInfo: Equatable {
    enum Kind: Equatable {
        case folder
        case wuaArchive
    }

    var kind: Kind
    var displayName: String
    /// From meta/meta.xml when available (folder dumps only).
    var titleID: String?
    var titleVersion: Int?
    /// Non-fatal problems worth showing the user (e.g. unexpected region).
    var warnings: [String] = []

    /// Expected build for this project: Tiago's European disc, EU v0.
    /// Other accepted releases (USA v16 / JP v16) warn rather than fail,
    /// because the finale hash check is the real gate.
    var summary: String {
        var parts = [displayName]
        if let titleID { parts.append("title \(titleID)") }
        if let titleVersion { parts.append("v\(titleVersion)") }
        return parts.joined(separator: " · ")
    }
}

enum GameDumpValidator {
    /// Title IDs are provisional guidance for warnings only; verify against
    /// the actual dump at finale time. The main.rpx hash decides.
    private static let knownTitleIDs: [String: String] = [
        "00050000101A6D00": "Japan",
        "00050000101A6E00": "USA",
        "00050000101A6F00": "Europe",
    ]

    static func validate(url: URL) -> Result<GameDumpInfo, Error> {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            return .failure(DumpError.notFound(url.lastPathComponent))
        }

        if !isDirectory.boolValue {
            guard url.pathExtension.lowercased() == "wua" else {
                return .failure(DumpError.unsupportedFile(url.lastPathComponent))
            }
            var info = GameDumpInfo(kind: .wuaArchive, displayName: url.lastPathComponent)
            info.warnings.append(
                "Archive contents are verified by the runtime on first launch; "
                + "the finale build still needs the extracted code/main.rpx.")
            return .success(info)
        }

        // Folder dump: must contain code/, content/, meta/ and code/main.rpx.
        for sub in ["code", "content", "meta"] {
            var subIsDir: ObjCBool = false
            let path = url.appendingPathComponent(sub).path
            guard fm.fileExists(atPath: path, isDirectory: &subIsDir), subIsDir.boolValue else {
                return .failure(DumpError.missingFolder(sub))
            }
        }
        let rpx = url.appendingPathComponent("code/main.rpx")
        guard fm.fileExists(atPath: rpx.path) else {
            return .failure(DumpError.missingMainExecutable)
        }

        var info = GameDumpInfo(kind: .folder, displayName: url.lastPathComponent)
        let metaURL = url.appendingPathComponent("meta/meta.xml")
        if let meta = MetaXMLParser.parse(url: metaURL) {
            info.titleID = meta.titleID
            info.titleVersion = meta.titleVersion
            if let titleID = meta.titleID {
                if let region = knownTitleIDs[titleID.uppercased()] {
                    if region != "Europe" {
                        info.warnings.append(
                            "This looks like the \(region) release; this project targets "
                            + "Europe v0. Accepted builds: USA v16, Japan v16, Europe v0.")
                    } else if let version = meta.titleVersion, version != 0 {
                        info.warnings.append(
                            "European dump is v\(version); the accepted European build is v0. "
                            + "The finale hash check will confirm.")
                    }
                } else {
                    info.warnings.append(
                        "Unrecognised title ID \(titleID); the finale hash check will decide.")
                }
            }
        } else {
            info.warnings.append("Could not read meta/meta.xml; layout looks right otherwise.")
        }
        return .success(info)
    }

    enum DumpError: LocalizedError {
        case notFound(String)
        case unsupportedFile(String)
        case missingFolder(String)
        case missingMainExecutable

        var errorDescription: String? {
            switch self {
            case .notFound(let name):
                return "\(name) could not be found."
            case .unsupportedFile(let name):
                return "\(name) is not a .wua archive or a dump folder."
            case .missingFolder(let name):
                return "Dump folder is missing its \(name)/ directory. "
                    + "Expected code/, content/ and meta/ side by side."
            case .missingMainExecutable:
                return "Dump folder has no code/main.rpx — that is the game "
                    + "executable the finale build recompiles."
            }
        }
    }
}

/// Minimal meta/meta.xml reader (title_id + title_version only).
enum MetaXMLParser {
    struct Meta {
        var titleID: String?
        var titleVersion: Int?
    }

    static func parse(url: URL) -> Meta? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let delegate = Delegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse() else { return nil }
        return delegate.meta
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        var meta = Meta()
        private var currentElement = ""
        private var text = ""

        func parser(_ parser: XMLParser, didStartElement elementName: String,
                    namespaceURI: String?, qualifiedName qName: String?,
                    attributes attributeDict: [String: String] = [:]) {
            currentElement = elementName
            text = ""
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            text += string
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String,
                    namespaceURI: String?, qualifiedName qName: String?) {
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            switch elementName {
            case "title_id":
                meta.titleID = value
            case "title_version":
                meta.titleVersion = Int(value)
            default:
                break
            }
            text = ""
        }
    }
}

/// Persists a security-scoped bookmark to the imported dump so the app can
/// re-open it across launches without asking the user to pick it again.
/// (The dump itself is copied into the container on import; the bookmark
/// covers the "keep original in Files" path and re-validation.)
enum DumpBookmarkStore {
    private static let key = "gameDumpBookmark"

    static func save(url: URL) {
        // Document-picker URLs are security-scoped: bookmark creation must
        // happen while access is active. (.withSecurityScope /
        // .withoutUI bookmark options are macOS-only; iOS uses [].)
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        if let data = try? url.bookmarkData(
            options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    static func resolve() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        var stale = false
        guard let url = try? URL(
            resolvingBookmarkData: data, options: [],
            relativeTo: nil, bookmarkDataIsStale: &stale) else {
            return nil
        }
        if stale { save(url: url) }
        return url
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}
