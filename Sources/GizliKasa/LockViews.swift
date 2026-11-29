import SwiftUI

struct SetupView: View {
    @EnvironmentObject var state: AppState
    @ViewState private var password = ""
    @ViewState private var confirm = ""

    private var problem: String? {
        if password.count < 8 { return "Parola en az 8 karakter olmalı." }
        if password != confirm { return "Parolalar eşleşmiyor." }
        return nil
    }

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "lock.shield.fill").font(.system(size: 56)).foregroundStyle(.tint)
            Text("GizliKasa'ya Hoş Geldiniz").font(.title.bold())
            Text("Bir ana parola belirleyin. Tüm dosyalarınız bu paroladan türetilen anahtarla AES-256 ile şifrelenecek.\n**Parolayı unutursanız dosyalarınız kurtarılamaz.**")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 380)
            VStack(spacing: 10) {
                SecureField("Ana parola", text: $password)
                SecureField("Ana parola (tekrar)", text: $confirm)
                    .onSubmit(submit)
            }
            .textFieldStyle(.roundedBorder)
            .frame(width: 300)
            if !password.isEmpty, let problem {
                Text(problem).font(.caption).foregroundStyle(.orange)
            }
            Button(action: submit) {
                if state.busy { ProgressView().controlSize(.small) } else { Text("Kasayı Oluştur") }
            }
            .keyboardShortcut(.defaultAction)
            .disabled(problem != nil || state.busy)
        }
        .padding(40)
    }

    private func submit() {
        guard problem == nil else { return }
        let pw = password
        password = ""; confirm = ""
        Task { await state.createVault(password: pw) }
    }
}

struct UnlockView: View {
    @EnvironmentObject var state: AppState
    @ViewState private var password = ""
    @ViewState private var wrong = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "lock.fill").font(.system(size: 52)).foregroundStyle(.tint)
            Text("GizliKasa Kilitli").font(.title.bold())
            SecureField("Ana parola", text: $password)
                .textFieldStyle(.roundedBorder)
                .frame(width: 280)
                .focused($focused)
                .onSubmit(submit)
                .disabled(state.busy)
            if wrong { Text("Parola yanlış.").font(.caption).foregroundStyle(.red) }
            Button(action: submit) {
                if state.busy { ProgressView().controlSize(.small) } else { Text("Kilidi Aç") }
            }
            .keyboardShortcut(.defaultAction)
            .disabled(password.isEmpty || state.busy)
        }
        .padding(40)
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
            Text("Ana Parolayı Değiştir").font(.headline)
            SecureField("Mevcut parola", text: $current)
            SecureField("Yeni parola (en az 8 karakter)", text: $new1)
            SecureField("Yeni parola (tekrar)", text: $new2)
            if let message { Text(message).font(.caption).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Vazgeç") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Değiştir") {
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
        .frame(width: 360)
    }
}
