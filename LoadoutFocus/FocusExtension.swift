import AppIntents
import AppKit
import ExtensionFoundation

/// macOS doesn't launch a quit app for a Focus change, but it does run this extension.
/// It only wakes Loadout, which then reads the current Focus and applies the matching profile.
@main
struct FocusExtension: AppIntentsExtension {}

enum LoadoutWaker {
    static func wake() async throws {
        // Loadout.app/Contents/Extensions/LoadoutFocus.appex
        let app = Bundle.main.bundleURL
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        // Marked as a login launch, so Loadout catches up without showing a window.
        let event = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass),
                                           eventID: AEEventID(kAEOpenApplication),
                                           targetDescriptor: nil,
                                           returnID: AEReturnID(kAutoGenerateReturnID),
                                           transactionID: AETransactionID(kAnyTransactionID))
        event.setParam(NSAppleEventDescriptor(enumCode: OSType(keyAELaunchedAsLogInItem)),
                       forKeyword: AEKeyword(keyAEPropData))
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        configuration.appleEvent = event
        _ = try await NSWorkspace.shared.openApplication(at: app, configuration: configuration)
    }
}
