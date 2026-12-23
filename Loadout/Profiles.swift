import Foundation

/// A named setup of Dock items and wallpaper that can be tied to a Focus.
struct Profile: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var changesDock = true
    /// Absolute paths to `.app` bundles in Dock order, mixed with `DockSpacer` entries.
    var dockApps: [String] = []
    /// Absolute paths to folders and Smart Folders shown as stacks on the right side of the Dock.
    var dockFolders: [String] = []
    /// Per-folder stack settings, keyed by folder path. A folder with no entry keeps whatever the Dock has.
    /// Optional so profiles saved before this existed still decode.
    var folderStyles: [String: DockFolderStyle]?
    var changesWallpaper = false
    var wallpaperPath: String?
    // Optional so profiles saved before these existed still decode.
    var symbol: String?
    var tint: ProfileTint?

    var displaySymbol: String { symbol ?? "square.stack.3d.up.fill" }
    var displayTint: ProfileTint { tint ?? .blue }

    /// `dockApps` without the spacers.
    var dockAppPaths: [String] { dockApps.filter { DockSpacer(entry: $0) == nil } }

    var appCountText: String { Self.count(dockAppPaths.count, "app") }
    var folderCountText: String { Self.count(dockFolders.count, "folder") }

    private static func count(_ n: Int, _ noun: String) -> String {
        "\(n) \(noun)\(n == 1 ? "" : "s")"
    }
}

/// A gap between Dock apps. Stored in `Profile.dockApps` as `spacer:<size>:<uuid>`, so old
/// profiles still decode and each spacer has its own id for the editor's list.
enum DockSpacer: String, CaseIterable {
    case normal, small

    private static let prefix = "spacer:"

    init?(entry: String) {
        guard entry.hasPrefix(Self.prefix) else { return nil }
        let size = entry.dropFirst(Self.prefix.count).prefix { $0 != ":" }
        self.init(rawValue: String(size))
    }

    /// A new, unique entry for `Profile.dockApps`.
    func makeEntry() -> String { "\(Self.prefix)\(rawValue):\(UUID().uuidString)" }

    /// The `tile-type` the Dock uses for this spacer.
    var tileType: String { self == .small ? "small-spacer-tile" : "spacer-tile" }

    init?(tileType: String) {
        guard let match = Self.allCases.first(where: { $0.tileType == tileType }) else { return nil }
        self = match
    }

    var title: String { self == .small ? "Small Spacer" : "Spacer" }
}

/// A search saved in Finder. It's a `.savedSearch` file, but the Dock shows its results as a stack.
enum SmartFolder {
    static let pathExtension = "savedSearch"

    /// Where Finder saves Smart Folders unless told otherwise.
    static var defaultLocation: URL {
        URL.libraryDirectory.appendingPathComponent("Saved Searches", isDirectory: true)
    }

    static func isSmartFolder(_ path: String) -> Bool {
        (path as NSString).pathExtension.caseInsensitiveCompare(pathExtension) == .orderedSame
    }

    /// The file name without its extension, or `nil` if this isn't a Smart Folder.
    static func name(_ path: String) -> String? {
        isSmartFolder(path) ? ((path as NSString).lastPathComponent as NSString).deletingPathExtension : nil
    }
}

/// How a folder stack looks in the Dock: the same three choices as the Dock's right-click menu.
/// Raw values are the ones the Dock stores in `com.apple.dock`.
struct DockFolderStyle: Codable, Hashable {
    enum Arrangement: Int, Codable, CaseIterable {
        case name = 1, dateAdded, dateModified, dateCreated, kind

        var title: String {
            switch self {
            case .name: "Name"
            case .dateAdded: "Date Added"
            case .dateModified: "Date Modified"
            case .dateCreated: "Date Created"
            case .kind: "Kind"
            }
        }

        /// The sort orders the Dock offers for Smart Folders. It has no Date Added there,
        /// and uses the value that means Kind for a normal folder as Last Opened.
        static let smartFolderCases: [Arrangement] = [.name, .dateModified, .dateCreated, .kind]

        func title(inSmartFolder: Bool) -> String {
            inSmartFolder && self == .kind ? "Last Opened" : title
        }
    }

    enum DisplayAs: Int, Codable, CaseIterable {
        case stack = 0, folder

        var title: String { self == .stack ? "Stack" : "Folder" }
    }

    enum ShowAs: Int, Codable, CaseIterable {
        case automatic = 0, fan, grid, list

        var title: String {
            switch self {
            case .automatic: "Automatic"
            case .fan: "Fan"
            case .grid: "Grid"
            case .list: "List"
            }
        }
    }

    var arrangement = Arrangement.name
    var displayAs = DisplayAs.stack
    var showAs = ShowAs.automatic
}

struct ProfileLibrary: Codable {
    var profiles: [Profile] = []
    /// Profile restored when no Focus is on.
    var defaultProfileID: UUID?
}

@MainActor
final class ProfileStore: ObservableObject {
    static let shared = ProfileStore()

    @Published var library: ProfileLibrary {
        didSet { save() }
    }

    private let persists: Bool

    private init() {
        library = Self.loadFromDisk()
        persists = true
    }

    #if DEBUG
    /// In-memory store for SwiftUI previews.
    init(preview library: ProfileLibrary) {
        self.library = library
        persists = false
    }
    #endif

    func profile(id: UUID?) -> Profile? {
        library.profiles.first { $0.id == id }
    }

    var defaultProfile: Profile? {
        profile(id: library.defaultProfileID)
    }

    // MARK: Persistence

    nonisolated static var fileURL: URL {
        #if FOCUS_EXTENSION
        // The extension is sandboxed, so the usual lookup points into its own container.
        let support = URL(fileURLWithPath: String(cString: getpwuid(getuid()).pointee.pw_dir))
            .appendingPathComponent("Library/Application Support", isDirectory: true)
        #else
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        #endif
        return support
            .appendingPathComponent("Loadout", isDirectory: true)
            .appendingPathComponent("profiles.json")
    }

    /// Read straight from disk so App Intents can list profiles without touching the main actor.
    nonisolated static func loadFromDisk() -> ProfileLibrary {
        guard let data = try? Data(contentsOf: fileURL),
              let library = try? JSONDecoder().decode(ProfileLibrary.self, from: data)
        else { return ProfileLibrary() }
        return library
    }

    private func save() {
        guard persists else { return }
        do {
            try FileManager.default.createDirectory(at: Self.fileURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(library).write(to: Self.fileURL, options: .atomic)
        } catch {
            NSLog("Loadout: failed to save profiles: \(error)")
        }
    }
}
