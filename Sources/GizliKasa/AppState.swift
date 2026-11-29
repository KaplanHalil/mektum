import AppKit
import Combine
import GizliKasaCore
import SwiftUI

@MainActor
final class AppState: ObservableObject {
    enum Phase { case setup, locked, unlocked }

    struct ImportStatus: Equatable {
        var fileName: String
        var index: Int
        var total: Int
        var fraction: Double
    }

    @Published private(set) var phase: Phase
    @Published private(set) var items: [VaultItem] = []
    @Published var selection: VaultItem.ID?
    @Published private(set) var busy = false
    @Published private(set) var importStatus: ImportStatus?
    @Published var errorMessage: String?
    /// İçe aktarma bittikten sonra silinip silinmeyeceği sorulacak orijinaller.
    @Published var originalsToOfferDeletion: [URL] = []
    @AppStorage("autoLockMinutes") var autoLockMinutes: Int = 5

    let vault: Vault
    private var failedAttempts = 0
    private var lastActivity = Date()
    private var idleTimer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var eventMonitor: Any?

    init(vault: Vault = Vault()) {
        self.vault = vault
        phase = vault.exists ? .locked : .setup
        installAutoLock()
    }

    var selectedItem: VaultItem? { items.first { $0.id == selection } }

    // MARK: - Parola

    func createVault(password: String) async {
        busy = true
        defer { busy = false }
        let vault = self.vault
        do {
            try await Task.detached(priority: .userInitiated) { try vault.create(password: password) }.value
            refresh()
            phase = .unlocked
            lastActivity = Date()
        } catch { errorMessage = error.localizedDescription }
    }

    /// Doğruysa true döner.
    func unlock(password: String) async -> Bool {
        busy = true
        defer { busy = false }
        // Kaba kuvvete karşı artan bekleme (PBKDF2 zaten yavaştır).
        if failedAttempts > 2 {
            try? await Task.sleep(nanoseconds: UInt64(min(failedAttempts - 2, 10)) * 1_000_000_000)
        }
        let vault = self.vault
        do {
            try await Task.detached(priority: .userInitiated) { try vault.unlock(password: password) }.value
            failedAttempts = 0
            refresh()
            phase = .unlocked
            lastActivity = Date()
            return true
        } catch {
            failedAttempts += 1
            return false
        }
    }

    func changePassword(current: String, new: String) async -> String? {
        let vault = self.vault
        do {
            try await Task.detached { try vault.changePassword(current: current, new: new) }.value
            return nil
        } catch { return error.localizedDescription }
    }

    func lock() {
        guard phase == .unlocked else { return }
        selection = nil
        items = []
        vault.lockVault()
        phase = .locked
        NotificationCenter.default.post(name: .vaultDidLock, object: nil)
    }

    // MARK: - Dosyalar

    func refresh() { items = vault.listItems() }

    func importFiles(_ urls: [URL]) {
        guard phase == .unlocked, importStatus == nil else { return }
        let files = Self.expand(urls)
        guard !files.isEmpty else { return }
        let vault = self.vault
        Task {
            var imported: [URL] = []
            var failures: [String] = []
            for (i, url) in files.enumerated() {
                importStatus = ImportStatus(fileName: url.lastPathComponent, index: i + 1,
                                            total: files.count, fraction: 0)
                do {
                    try await Task.detached(priority: .userInitiated) {
                        _ = try vault.importFile(at: url) { f in
                            Task { @MainActor in self.importStatus?.fraction = f }
                        }
                    }.value
                    imported.append(url)
                } catch {
                    failures.append("\(url.lastPathComponent): \(error.localizedDescription)")
                }
                refresh()
            }
            importStatus = nil
            if !failures.isEmpty { errorMessage = failures.joined(separator: "\n") }
            if !imported.isEmpty { originalsToOfferDeletion = imported }
        }
    }

    /// Klasörleri içindeki dosyalara açar (gizli dosyalar hariç).
    private static func expand(_ urls: [URL]) -> [URL] {
        var out: [URL] = []
        let fm = FileManager.default
        for url in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                let e = fm.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey],
                                      options: [.skipsHiddenFiles, .skipsPackageDescendants])
                while let f = e?.nextObject() as? URL {
                    if (try? f.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true { out.append(f) }
                }
            } else {
                out.append(url)
            }
        }
        return out
    }

    /// Kullanıcı onayıyla orijinalleri kalıcı olarak siler.
    func deleteOriginals(_ urls: [URL]) {
        var failures: [String] = []
        for url in urls {
            // Üzerine rastgele veri yazmak SSD/APFS'de garanti değildir; yine de düz kopyayı bozar.
            if let h = FileHandle(forWritingAtPath: url.path) {
                let size = (try? h.seekToEnd()) ?? 0
                try? h.seek(toOffset: 0)
                var left = size
                while left > 0 {
                    let n = Int(min(left, 1 << 20))
                    try? h.write(contentsOf: Data(count: n))
                    left -= UInt64(n)
                }
                try? h.close()
            }
            do { try FileManager.default.removeItem(at: url) }
            catch { failures.append(url.lastPathComponent) }
        }
        if !failures.isEmpty { errorMessage = "Silinemedi: " + failures.joined(separator: ", ") }
    }

    func delete(_ item: VaultItem) {
        do {
            try vault.delete(item)
            if selection == item.id { selection = nil }
            refresh()
        } catch { errorMessage = error.localizedDescription }
    }

    func export(_ item: VaultItem) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = item.name
        panel.message = "Dikkat: dosya ŞİFRESİZ olarak kaydedilecek."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let vault = self.vault
        Task {
            busy = true
            defer { busy = false }
            do { try await Task.detached { try vault.export(item, to: url) }.value }
            catch { errorMessage = error.localizedDescription }
        }
    }

    func pickFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.prompt = "Şifrele ve Ekle"
        if panel.runModal() == .OK { importFiles(panel.urls) }
    }

    // MARK: - Otomatik kilit

    func noteActivity() { lastActivity = Date() }

    private func installAutoLock() {
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            observers.append(ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.lock() }
            })
        }
        observers.append(DistributedNotificationCenter.default().addObserver(
            forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main
        ) { [weak self] _ in Task { @MainActor in self?.lock() } })

        eventMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel, .mouseMoved]
        ) { [weak self] event in
            Task { @MainActor in self?.noteActivity() }
            return event
        }

        idleTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.phase == .unlocked, self.autoLockMinutes > 0,
                      !PlaybackActivity.shared.isPlaying else { return }
                if Date().timeIntervalSince(self.lastActivity) > Double(self.autoLockMinutes) * 60 {
                    self.lock()
                }
            }
        }
    }
}

extension Notification.Name {
    static let vaultDidLock = Notification.Name("GizliKasa.vaultDidLock")
}

/// Video oynarken hareketsizlik kilidini erteler.
@MainActor final class PlaybackActivity {
    static let shared = PlaybackActivity()
    var isPlaying = false
}
