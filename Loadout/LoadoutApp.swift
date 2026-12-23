import SwiftUI

@main
struct LoadoutApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.openWindow) private var openWindow
    @StateObject private var store = ProfileStore.shared
    @StateObject private var applier = ProfileApplier.shared

    var body: some Scene {
        let _ = appDelegate.openMainWindow = { openWindow(id: "main") }

        MenuBarExtra {
            MenuPanel()
                .environmentObject(store)
                .environmentObject(applier)
        } label: {
            Image(systemName: store.profile(id: applier.activeProfileID)?.displaySymbol ?? "dock.rectangle")
        }
        .menuBarExtraStyle(.window)

        Window("Loadout", id: "main") {
            SettingsView()
                .environmentObject(store)
                .environmentObject(applier)
                .frame(minWidth: 820, minHeight: 600)
                .activatesApp()
        }
        .windowStyle(.hiddenTitleBar)
        // macOS may launch the app in the background to run the Focus filter; don't pop a window then.
        .defaultLaunchBehavior(.suppressed)

        Window("Welcome to Loadout", id: "onboarding") {
            OnboardingView()
                .activatesApp()
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        .defaultLaunchBehavior(UserDefaults.standard.bool(forKey: "hasCompletedOnboarding") ? .suppressed : .presented)
    }
}

/// Opens the main window when someone launches Loadout from Finder, Spotlight or Launchpad.
/// macOS lets people hide our menu bar icon, and then this is the only way to reach the app.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var openMainWindow: (() -> Void)?

    /// Set when macOS runs one of our intents, which can launch the app in the background.
    static var ranIntent = false

    /// True while handling an open from login or from our Focus extension, neither of which should show a window.
    private static var isSilentOpen: Bool {
        NSAppleEventManager.shared().currentAppleEvent?
            .paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == keyAELaunchedAsLogInItem
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let isDefaultLaunch = notification.userInfo?[NSApplication.launchIsDefaultUserInfoKey] as? Bool ?? true
        let mayShowWindow = isDefaultLaunch && !Self.isSilentOpen
            && UserDefaults.standard.bool(forKey: "hasCompletedOnboarding")
        // A launch for a shortcut can look like a normal one,
        // so give the intent a moment to arrive before showing a window.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            if mayShowWindow, !Self.ranIntent, !WindowActivation.hasOpenWindows {
                self.openMainWindow?()
            }
            // After the check above, because reading the Focus can run our profile query and set `ranIntent`.
            Task { await ProfileApplier.shared.catchUpWithFocus() }
        }
    }

    /// Runs when the app is opened while it's already running.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if Self.isSilentOpen {
            Task { await ProfileApplier.shared.catchUpWithFocus() }
            return false
        }
        // With a window already open (or minimised), the system brings it forward by itself.
        guard !WindowActivation.hasOpenWindows else { return true }
        openMainWindow?()
        return false
    }
}

/// A menu-bar-only app has no menu bar of its own, so moving the mouse to the top of the screen hands
/// the menu bar (and focus) to another app and our window drops behind it. While any of our windows
/// is open, act like a normal app instead: own menu bar, Dock icon, ⌘-Tab. Go back to menu-bar-only
/// once the last window closes.
@MainActor
enum WindowActivation {
    private static var openWindows = 0
    static var hasOpenWindows: Bool { openWindows > 0 }

    static func windowOpened() {
        openWindows += 1
        // An app that starts menu-bar-only gets a blank Dock tile when it turns regular,
        // unless it hands over its icon explicitly.
        NSApp.applicationIconImage = NSImage(named: NSImage.applicationIconName)
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }

    static func windowClosed() {
        openWindows = max(openWindows - 1, 0)
        if openWindows == 0 {
            NSApp.setActivationPolicy(.accessory)
        }
    }
}

extension View {
    func activatesApp() -> some View {
        onAppear { WindowActivation.windowOpened() }
            .onDisappear { WindowActivation.windowClosed() }
    }
}
