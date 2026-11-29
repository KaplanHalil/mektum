import AppKit
import SwiftUI

@main
struct HushboxApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var state = AppState()

    var body: some Scene {
        Window("Hushbox", id: "main") {
            RootView()
                .environmentObject(state)
                .frame(minWidth: 900, minHeight: 520)
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Add Files…") { state.pickFiles() }
                    .keyboardShortcut("o")
                    .disabled(state.phase != .unlocked)
                Button("New Folder…") {
                    NotificationCenter.default.post(name: .newFolderRequested, object: nil)
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(state.phase != .unlocked)
            }
            CommandGroup(after: .appSettings) {
                Divider()
                Button("Lock Vault") { state.lock() }
                    .keyboardShortcut("l")
                    .disabled(state.phase != .unlocked)
                Button("Panic (Lock & Hide)") { state.panic() }
                    .keyboardShortcut("h", modifiers: [.command, .option, .control])
            }
        }

        Settings {
            SettingsView().environmentObject(state)
        }
    }
}

struct RootView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        switch state.phase {
        case .setup: SetupView()
        case .locked: UnlockView()
        case .unlocked: LibraryView()
        }
    }
}

/// The app icon as a SwiftUI view (used on the lock screens).
struct AppLogo: View {
    let size: CGFloat
    var body: some View {
        Image(nsImage: NSApp.applicationIconImage)
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
    }
}

/// macOS-level hardening so the app leaves as few traces as possible.
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var windowObserver: NSObjectProtocol?

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Don't save window state (and its snapshots) to ~/Library/Saved Application State.
        UserDefaults.standard.set(false, forKey: "NSQuitAlwaysKeepsWindows")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        // Never add anything to Recent Items.
        NSDocumentController.shared.clearRecentDocuments(nil)

        harden(NSApp.windows)
        windowObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main
        ) { [weak self] note in
            if let w = note.object as? NSWindow { self?.harden([w]) }
        }
    }

    private func harden(_ windows: [NSWindow]) {
        for w in windows {
            // Hidden from screenshots, screen recording and screen sharing.
            w.sharingType = .none
            w.isRestorable = false
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        PanicHotKey.shared.unregister()
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }
}
