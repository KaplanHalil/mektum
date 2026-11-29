import AppKit
import Combine
import HushboxCore
import SwiftUI

/// Sidebar destinations.
enum SidebarItem: Hashable {
    case all
    case unfiled
    case folder(UUID)
    case tag(String)
}

/// When the vault should lock itself after the app leaves the foreground.
enum BackgroundLockMode: String, CaseIterable, Identifiable {
    case never, whenHidden, whenInactive
    var id: String { rawValue }
    var title: String {
        switch self {
        case .never: return "Never"
        case .whenHidden: return "When Hushbox is hidden or minimized"
        case .whenInactive: return "When I switch to another app"
        }
    }
}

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
    @Published private(set) var folders: [VaultFolder] = []
    @Published private(set) var tags: [String] = []
    @Published var sidebar: SidebarItem? = .all
    @Published var selection: VaultItem.ID?
    @Published var search = ""
    @Published private(set) var busy = false
    @Published private(set) var importStatus: ImportStatus?
    @Published var errorMessage: String?
    /// Originals the user is offered to delete after a successful import.
    @Published var originalsToOfferDeletion: [URL] = []
    @Published private(set) var migratedLegacyVault = false

    @AppStorage("autoLockMinutes") var autoLockMinutes: Int = 5
    @AppStorage("backgroundLock") var backgroundLockRaw: String = BackgroundLockMode.whenHidden.rawValue
    @AppStorage("panicHotKeyEnabled") var panicHotKeyEnabled: Bool = true {
        didSet { updatePanicHotKey() }
    }
    @AppStorage("panicQuits") var panicQuits: Bool = false

    var backgroundLock: BackgroundLockMode {
        get { BackgroundLockMode(rawValue: backgroundLockRaw) ?? .whenHidden }
        set { backgroundLockRaw = newValue.rawValue; objectWillChange.send() }
    }

    let vault: Vault
    private var failedAttempts = 0
    private var lastActivity = Date()
    private var idleTimer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var eventMonitor: Any?

    init() {
        migratedLegacyVault = Vault.migrateLegacyVault()
        vault = Vault()
        phase = vault.exists ? .locked : .setup
        installAutoLock()
        PanicHotKey.shared.action = { [weak self] in self?.panic() }
        updatePanicHotKey()
    }

    // MARK: - Derived data

    var selectedItem: VaultItem? { items.first { $0.id == selection } }

    var visibleItems: [VaultItem] {
        var list: [VaultItem]
        switch sidebar ?? .all {
        case .all: list = items
        case .unfiled: list = items.filter { $0.folderID == nil }
        case .folder(let id): list = items.filter { $0.folderID == id }
        case .tag(let t): list = items.filter { $0.tags.contains(t) }
        }
        if !search.isEmpty {
            list = list.filter { item in
                item.name.localizedCaseInsensitiveContains(search)
                    || item.tags.contains { $0.localizedCaseInsensitiveContains(search) }
            }
        }
        return list
    }

    var sidebarTitle: String {
        switch sidebar ?? .all {
        case .all: return "All Files"
        case .unfiled: return "Unfiled"
        case .folder(let id): return folders.first { $0.id == id }?.name ?? "Folder"
        case .tag(let t): return "#\(t)"
        }
    }

    func folderName(_ id: UUID?) -> String? {
        guard let id else { return nil }
        return folders.first { $0.id == id }?.name
    }

    func count(for item: SidebarItem) -> Int {
        switch item {
        case .all: return items.count
        case .unfiled: return items.filter { $0.folderID == nil }.count
        case .folder(let id): return items.filter { $0.folderID == id }.count
        case .tag(let t): return items.filter { $0.tags.contains(t) }.count
        }
    }

    // MARK: - Password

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

    /// Returns true when the password was correct.
    func unlock(password: String) async -> Bool {
        busy = true
        defer { busy = false }
        // Growing delay against brute force (PBKDF2 is slow on its own as well).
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
        search = ""
        items = []
        folders = []
        tags = []
        vault.lockVault()
        phase = .locked
        NotificationCenter.default.post(name: .vaultDidLock, object: nil)
    }

    /// Panic: stop playback, lock and hide the app instantly (or quit).
    func panic() {
        lock()
        if panicQuits {
            NSApp.terminate(nil)
        } else {
            NSApp.hide(nil)
        }
    }

    // MARK: - Files

    func refresh() {
        items = vault.listItems()
        folders = vault.listFolders()
        tags = vault.allTags()
        if case .folder(let id) = sidebar, !folders.contains(where: { $0.id == id }) { sidebar = .all }
        if case .tag(let t) = sidebar, !tags.contains(t) { sidebar = .all }
        if let s = selection, !items.contains(where: { $0.id == s }) { selection = nil }
    }

    /// Imports files. When no explicit folder is given, the current sidebar folder/tag is used.
    func importFiles(_ urls: [URL], into folderOverride: UUID?? = nil) {
        guard phase == .unlocked, importStatus == nil else { return }
        let files = Self.expand(urls)
        guard !files.isEmpty else { return }
        var folderID: UUID?
        var tags: [String] = []
        if let folderOverride {
            folderID = folderOverride
        } else {
            switch sidebar ?? .all {
            case .folder(let id): folderID = id
            case .tag(let t): tags = [t]
            default: break
            }
        }
        let vault = self.vault
        let targetFolder = folderID
        let targetTags = tags
        Task {
            var imported: [URL] = []
            var failures: [String] = []
            for (i, url) in files.enumerated() {
                importStatus = ImportStatus(fileName: url.lastPathComponent, index: i + 1,
                                            total: files.count, fraction: 0)
                do {
                    try await Task.detached(priority: .userInitiated) {
                        _ = try vault.importFile(at: url, folderID: targetFolder, tags: targetTags) { f in
                            Task { @MainActor in self.importStatus?.fraction = f }
                        }
                    }.value
                    imported.append(url)
                } catch {
                    failures.append("\(url.lastPathComponent): \(error.localizedDescription)")
                }
                if phase != .unlocked { break } // locked mid-import
                refresh()
            }
            importStatus = nil
            if !failures.isEmpty { errorMessage = failures.joined(separator: "\n") }
            if !imported.isEmpty, phase == .unlocked { originalsToOfferDeletion = imported }
        }
    }

    /// Expands folders into the files they contain (hidden files skipped).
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

    /// Permanently deletes the originals after the user confirmed.
    func deleteOriginals(_ urls: [URL]) {
        var failures: [String] = []
        for url in urls {
            // Overwriting is not guaranteed to destroy data on SSD/APFS, but it does wipe the plain copy.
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
        if !failures.isEmpty { errorMessage = "Could not delete: " + failures.joined(separator: ", ") }
    }

    func delete(_ item: VaultItem) {
        perform { try $0.delete(item) }
    }

    func move(_ ids: [UUID], to folder: UUID?) {
        perform { try $0.move(ids, to: folder) }
    }

    func setTags(_ tags: [String], for item: VaultItem) {
        perform { try $0.setTags(tags, for: item.id) }
    }

    @discardableResult
    func createFolder(named name: String) -> VaultFolder? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        do {
            let f = try vault.createFolder(named: trimmed)
            refresh()
            return f
        } catch { errorMessage = error.localizedDescription; return nil }
    }

    func renameFolder(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        perform { try $0.renameFolder(id, to: trimmed) }
    }

    func deleteFolder(_ id: UUID) {
        perform { try $0.deleteFolder(id) }
    }

    func rename(_ item: VaultItem, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        perform { try $0.rename(item, to: trimmed) }
    }

    private func perform(_ op: (Vault) throws -> Void) {
        do { try op(vault) } catch { errorMessage = error.localizedDescription }
        refresh()
    }

    func export(_ item: VaultItem) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = item.name
        panel.message = "Warning: the file will be saved UNENCRYPTED."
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
        guard phase == .unlocked else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.prompt = "Encrypt & Add"
        panel.message = "Files will be encrypted with AES-256 and added to \(sidebarTitle)."
        if panel.runModal() == .OK { importFiles(panel.urls) }
    }

    // MARK: - Panic hot key

    private func updatePanicHotKey() {
        if panicHotKeyEnabled { PanicHotKey.shared.register() } else { PanicHotKey.shared.unregister() }
    }

    // MARK: - Auto lock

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

        // Background lock.
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: NSApplication.didHideNotification, object: nil,
                                        queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.backgroundLock != .never else { return }
                self.lock()
            }
        })
        observers.append(nc.addObserver(forName: NSWindow.didMiniaturizeNotification, object: nil,
                                        queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.backgroundLock != .never else { return }
                self.lock()
            }
        })
        observers.append(nc.addObserver(forName: NSApplication.didResignActiveNotification, object: nil,
                                        queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.backgroundLock == .whenInactive else { return }
                self.lock()
            }
        })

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
    static let vaultDidLock = Notification.Name("Hushbox.vaultDidLock")
}

/// Postpones the idle lock while media is playing.
@MainActor final class PlaybackActivity {
    static let shared = PlaybackActivity()
    var isPlaying = false
}
