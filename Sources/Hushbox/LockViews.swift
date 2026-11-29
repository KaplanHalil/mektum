import SwiftUI

struct LockScreenBackground: View {
    var body: some View {
        LinearGradient(colors: [Color(red: 0.13, green: 0.10, blue: 0.30), Color(red: 0.05, green: 0.04, blue: 0.12)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
            .ignoresSafeArea()
    }
}

struct SetupView: View {
    @EnvironmentObject var state: AppState
    @ViewState private var password = ""
    @ViewState private var confirm = ""

    private var problem: String? {
        if password.count < 8 { return "Use at least 8 characters." }
        if password != confirm { return "Passwords don't match." }
        return nil
    }

    var body: some View {
        ZStack {
            LockScreenBackground()
            VStack(spacing: 18) {
                AppLogo(size: 96)
                Text("Welcome to Hushbox").font(.title.bold())
                Text("Choose a master password. Every file you add is encrypted with AES-256 using a key derived from it.\n**If you forget it, your files cannot be recovered.**")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: 400)
                VStack(spacing: 10) {
                    SecureField("Master password", text: $password)
                    SecureField("Confirm master password", text: $confirm)
                        .onSubmit(submit)
                }
                .textFieldStyle(.roundedBorder)
                .frame(width: 300)
                PasswordStrengthBar(password: password).frame(width: 300)
                if !password.isEmpty, let problem {
                    Text(problem).font(.caption).foregroundStyle(.orange)
                }
                Button(action: submit) {
                    if state.busy { ProgressView().controlSize(.small) } else { Text("Create Vault") }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(problem != nil || state.busy)
            }
            .padding(40)
        }
        .environment(\.colorScheme, .dark)
    }

    private func submit() {
        guard problem == nil else { return }
        let pw = password
        password = ""; confirm = ""
        Task { await state.createVault(password: pw) }
    }
}

struct PasswordStrengthBar: View {
    let password: String

    private var score: Int {
        var s = 0
        if password.count >= 8 { s += 1 }
        if password.count >= 12 { s += 1 }
        if password.count >= 16 { s += 1 }
        let classes = [password.contains(where: \.isLowercase), password.contains(where: \.isUppercase),
                       password.contains(where: \.isNumber),
                       password.contains(where: { !$0.isLetter && !$0.isNumber })].filter { $0 }.count
        if classes >= 3 { s += 1 }
        return min(s, 4)
    }

    var body: some View {
        let colors: [Color] = [.red, .orange, .yellow, .green, .green]
        let labels = ["Too short", "Weak", "Fair", "Good", "Strong"]
        HStack(spacing: 8) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule().fill(colors[score]).frame(width: geo.size.width * CGFloat(score) / 4)
                }
            }
            .frame(height: 5)
            Text(password.isEmpty ? " " : labels[score]).font(.caption2).foregroundStyle(.secondary)
                .frame(width: 60, alignment: .trailing)
        }
        .animation(.easeOut(duration: 0.2), value: score)
    }
}

struct UnlockView: View {
    @EnvironmentObject var state: AppState
    @ViewState private var password = ""
    @ViewState private var wrong = false
    @FocusState private var focused: Bool

    var body: some View {
        ZStack {
            LockScreenBackground()
            VStack(spacing: 18) {
                AppLogo(size: 96)
                Text("Hushbox is locked").font(.title.bold())
                if state.migratedLegacyVault {
                    Text("Your existing vault was moved over — unlock it with the same password.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                SecureField("Master password", text: $password)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 280)
                    .focused($focused)
                    .onSubmit(submit)
                    .disabled(state.busy)
                if wrong { Text("Incorrect password.").font(.caption).foregroundStyle(.red) }
                Button(action: submit) {
                    if state.busy { ProgressView().controlSize(.small) } else { Text("Unlock") }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(password.isEmpty || state.busy)
            }
            .padding(40)
        }
        .environment(\.colorScheme, .dark)
        .onAppear { focused = true }
    }

    private func submit() {
        guard !password.isEmpty, !state.busy else { return }
        let pw = password
        password = ""
        Task {
            wrong = !(await state.unlock(password: pw))
            if wrong { focused = true }
        }
    }
}

struct ChangePasswordView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    @ViewState private var current = ""
    @ViewState private var new1 = ""
    @ViewState private var new2 = ""
    @ViewState private var message: String?
    @ViewState private var working = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Change Master Password").font(.headline)
            SecureField("Current password", text: $current)
            SecureField("New password (at least 8 characters)", text: $new1)
            SecureField("Confirm new password", text: $new2)
            PasswordStrengthBar(password: new1)
            if let message { Text(message).font(.caption).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Change") {
                    working = true
                    Task {
                        message = await state.changePassword(current: current, new: new1)
                        working = false
                        if message == nil { dismiss() }
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(working || new1.count < 8 || new1 != new2 || current.isEmpty)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(20)
        .frame(width: 380)
    }
}
