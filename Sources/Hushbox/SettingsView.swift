import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var state: AppState
    @ViewState private var showChangePassword = false

    var body: some View {
        Form {
            Section("Locking") {
                Picker("Lock after inactivity", selection: $state.autoLockMinutes) {
                    Text("1 minute").tag(1)
                    Text("5 minutes").tag(5)
                    Text("15 minutes").tag(15)
                    Text("30 minutes").tag(30)
                    Text("Never").tag(0)
                }
                Picker("Lock when in background", selection: Binding(
                    get: { state.backgroundLock }, set: { state.backgroundLock = $0 })) {
                    ForEach(BackgroundLockMode.allCases) { Text($0.title).tag($0) }
                }
                if state.backgroundLock == .whenInactive {
                    Text("Tip: with this option, dragging files in from Finder locks the vault. Use Add Files (⌘O) instead.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text("Hushbox always locks when your Mac sleeps, the screen locks or you switch users.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Panic") {
                Toggle("Enable panic shortcut \(PanicHotKey.displayString)", isOn: $state.panicHotKeyEnabled)
                Toggle("Quit Hushbox instead of hiding it", isOn: $state.panicQuits)
                Text("Works from any app. Instantly stops playback, locks the vault and hides Hushbox.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Security") {
                Button("Change Master Password…") { showChangePassword = true }
                    .disabled(state.phase == .setup)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .sheet(isPresented: $showChangePassword) { ChangePasswordView().environmentObject(state) }
    }
}
