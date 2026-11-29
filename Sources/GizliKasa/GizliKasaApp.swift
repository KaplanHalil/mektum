import AppKit
import SwiftUI

@main
struct GizliKasaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var state = AppState()

    var body: some Scene {
        Window("GizliKasa", id: "main") {
            RootView()
                .environmentObject(state)
                .frame(minWidth: 760, minHeight: 480)
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Dosya Ekle…") { state.pickFiles() }
                    .keyboardShortcut("o")
                    .disabled(state.phase != .unlocked)
            }
        }
    }
}

struct RootView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        switch state.phase {
        case .setup: SetupView()
        case .locked: UnlockView()
        case .unlocked: VaultView()
        }
    }
}

/// macOS seviyesinde iz bırakmamaya yönelik sertleştirmeler.
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var windowObserver: NSObjectProtocol?

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Pencere durumunu (ve içindeki görüntüyü) ~/Library/Saved Application State'e kaydetme.
        UserDefaults.standard.set(false, forKey: "NSQuitAlwaysKeepsWindows")
        UserDefaults.standard.set(false, forKey: "ApplePersistenceIgnoreState")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        // "Son Kullanılanlar" listesine hiçbir şey ekleme.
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
            // Ekran görüntüsü / ekran kaydı / ekran paylaşımında pencere içeriği görünmez.
            w.sharingType = .none
            w.isRestorable = false
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }
}
