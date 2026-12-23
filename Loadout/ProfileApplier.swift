import AppIntents
import AppKit

enum ActivationSource: String {
    case focus, manual, shortcut
}

@MainActor
final class ProfileApplier: ObservableObject {
    static let shared = ProfileApplier()

    @Published private(set) var activeProfileID: UUID?
    @Published private(set) var activationSource: ActivationSource?
    @Published private(set) var lastError: String?

    private var pendingTask: Task<Void, Never>?
    private var pendingProfileID: UUID?

    private enum Keys {
        static let profile = "activeProfileID"
        static let source = "activationSource"
        static let focusProfile = "lastFocusProfileID"
    }

    /// Restores what was active when the app last quit, so the panel isn't blank after a relaunch.
    init() {
        let defaults = UserDefaults.standard
        activeProfileID = defaults.string(forKey: Keys.profile).flatMap(UUID.init(uuidString:))
        activationSource = defaults.string(forKey: Keys.source).flatMap(ActivationSource.init(rawValue:))
    }

    /// The profile the last handled Focus change asked for, or `nil` if that change was a Focus turning off.
    private var lastFocusProfileID: UUID? {
        get {
            // Nothing stored yet when updating from a version that didn't track this.
            guard let stored = UserDefaults.standard.string(forKey: Keys.focusProfile) else {
                let store = ProfileStore.shared
                return activationSource == .focus && activeProfileID != store.library.defaultProfileID
                    ? activeProfileID : nil
            }
            return UUID(uuidString: stored)
        }
        set { UserDefaults.standard.set(newValue?.uuidString ?? "", forKey: Keys.focusProfile) }
    }

    /// Runs at launch, and when our Focus extension wakes the app because it wasn't running for a Focus change.
    /// Only acts if the Focus really changed, so a profile picked by hand survives a relaunch.
    func catchUpWithFocus() async {
        let current: UUID?
        do {
            current = try await LoadoutFilter.current.profile?.id
        } catch SetFocusFilterIntentError.notFound {
            current = nil // No Focus that uses Loadout is on.
        } catch {
            NSLog("Loadout: couldn't read the current Focus: \(error)")
            return
        }
        // A live change that arrived in the meantime is newer than what we just read.
        guard pendingTask == nil, current != lastFocusProfileID else { return }
        focusChanged(to: current)
    }

    /// Called by the Focus filter. `nil` means the Focus that used Loadout turned off.
    func focusChanged(to profileID: UUID?) {
        // Switching Focus A → B can deliver "A off" and "B on" in either order,
        // so an "off" never overrides an "on" that is still waiting to be applied.
        if profileID == nil, pendingTask != nil, pendingProfileID != nil { return }

        pendingTask?.cancel()
        pendingProfileID = profileID
        pendingTask = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            pendingTask = nil
            lastFocusProfileID = profileID
            let store = ProfileStore.shared
            if let profile = store.profile(id: profileID) ?? store.defaultProfile {
                apply(profile, source: .focus)
            }
        }
    }

    func apply(_ profile: Profile, source: ActivationSource = .manual) {
        lastError = nil
        // An empty list almost always means "not set up yet", so leave the Dock alone rather than wipe it.
        if profile.changesDock, !(profile.dockAppPaths.isEmpty && profile.dockFolders.isEmpty) {
            DockManager.setDock(apps: profile.dockApps, folders: profile.dockFolders,
                                folderStyles: profile.folderStyles ?? [:],
                                managedFolders: Set(ProfileStore.shared.library.profiles
                                    .filter(\.changesDock).flatMap(\.dockFolders)))
        }
        if profile.changesWallpaper, let path = profile.wallpaperPath {
            do {
                try setWallpaper(URL(fileURLWithPath: path))
            } catch {
                lastError = "Couldn't set wallpaper: \(error.localizedDescription)"
            }
        }
        activeProfileID = profile.id
        activationSource = source
        persist()
    }

    #if DEBUG
    /// Sets the active state without touching the Dock or wallpaper, for previews.
    func previewActivate(_ id: UUID, source: ActivationSource) {
        activeProfileID = id
        activationSource = source
    }
    #endif

    private func persist() {
        let defaults = UserDefaults.standard
        defaults.set(activeProfileID?.uuidString, forKey: Keys.profile)
        defaults.set(activationSource?.rawValue, forKey: Keys.source)
    }

    /// Sets the image on every display, keeping each display's current scaling options.
    private func setWallpaper(_ url: URL) throws {
        let workspace = NSWorkspace.shared
        for screen in NSScreen.screens {
            try workspace.setDesktopImageURL(url, for: screen,
                                             options: workspace.desktopImageOptions(for: screen) ?? [:])
        }
    }
}
