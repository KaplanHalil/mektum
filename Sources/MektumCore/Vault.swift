import CryptoKit
import Foundation
import UniformTypeIdentifiers

/// Kasadaki bir dosyanın meta verisi. Yalnızca şifreli dizin (index.bin) içinde saklanır.
public struct VaultItem: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public let size: UInt64
    public let addedAt: Date
    /// Bu dosyaya özel rastgele AES-256 anahtarı (index ile birlikte DEK ile şifreli).
    let fileKey: Data
    /// İçinde bulunduğu klasör (nil = kök).
    public var folderID: UUID?
    public var tags: [String]

    init(id: UUID, name: String, size: UInt64, addedAt: Date, fileKey: Data,
         folderID: UUID? = nil, tags: [String] = []) {
        self.id = id; self.name = name; self.size = size; self.addedAt = addedAt
        self.fileKey = fileKey; self.folderID = folderID; self.tags = tags
    }

    // Eski (v0.1) dizinlerde folderID/tags alanları yok: geriye dönük uyumlu çözümleme.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        size = try c.decode(UInt64.self, forKey: .size)
        addedAt = try c.decode(Date.self, forKey: .addedAt)
        fileKey = try c.decode(Data.self, forKey: .fileKey)
        folderID = try c.decodeIfPresent(UUID.self, forKey: .folderID)
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
    }

    public var fileExtension: String { (name as NSString).pathExtension.lowercased() }
    public var utType: UTType? { UTType(filenameExtension: fileExtension) }

    public enum Kind: String, Sendable { case video, audio, pdf, image, text, other }

    /// Text formats macOS doesn't (reliably) classify as text.
    static let extraTextExtensions: Set<String> = [
        "json", "jsonl", "ndjson", "geojson", "log", "env", "ini", "toml", "conf", "cfg",
        "properties", "srt", "vtt", "csv", "tsv", "md", "yaml", "yml",
    ]

    public var isJSON: Bool { ["json", "geojson", "jsonl", "ndjson"].contains(fileExtension) }

    public var kind: Kind {
        if Self.extraTextExtensions.contains(fileExtension) { return .text }
        guard let t = utType else { return .other }
        if t.conforms(to: .pdf) { return .pdf }
        if t.conforms(to: .movie) || t.conforms(to: .video) { return .video }
        if t.conforms(to: .audio) { return .audio }
        if t.conforms(to: .image) { return .image }
        if t.conforms(to: .text) || t.conforms(to: .sourceCode) || t.conforms(to: .json) { return .text }
        return .other
    }
}

/// Diskteki açık başlık: gizli bilgi içermez.
struct VaultHeader: Codable {
    var version: Int
    var salt: Data
    var iterations: UInt32
    /// Paroladan türeyen KEK ile şifrelenmiş ana anahtar (DEK).
    var wrappedKey: Data
}

/// Kasa içi klasör. Adı da şifreli dizinde saklanır.
public struct VaultFolder: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public let createdAt: Date
}

private struct VaultIndex: Codable {
    var items: [VaultItem]
    var folders: [VaultFolder]

    init(items: [VaultItem], folders: [VaultFolder]) { self.items = items; self.folders = folders }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = try c.decode([VaultItem].self, forKey: .items)
        folders = try c.decodeIfPresent([VaultFolder].self, forKey: .folders) ?? []
    }
}

/// Şifreli kasa. Tüm içerik `root` altında, rastgele adlarla ve şifreli tutulur.
public final class Vault: @unchecked Sendable {
    public let root: URL
    private var masterKey: SymmetricKey?
    private var items: [VaultItem] = []
    private var folders: [VaultFolder] = []
    private let lock = NSLock()
    private static let headerAAD = Data("GizliKasa.header.v1".utf8)
    private static let indexAAD = Data("GizliKasa.index.v1".utf8)

    private var headerURL: URL { root.appendingPathComponent("vault.json") }
    private var indexURL: URL { root.appendingPathComponent("index.bin") }
    private var blobsURL: URL { root.appendingPathComponent("blobs", isDirectory: true) }

    /// Varsayılan konum: ~/Library/Application Support/Mektum/.vault (Finder'da gizli).
    /// Geliştirme/test için MEKTUM_VAULT_PATH ortam değişkeniyle değiştirilebilir.
    public static var defaultLocation: URL {
        if let custom = ProcessInfo.processInfo.environment["MEKTUM_VAULT_PATH"], !custom.isEmpty {
            return URL(fileURLWithPath: custom, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Mektum", isDirectory: true)
            .appendingPathComponent(".vault", isDirectory: true)
    }

    public init(root: URL = Vault.defaultLocation) {
        self.root = root
    }

    /// Uygulamanın eski adlarıyla (GizliKasa, Hushbox) oluşturulmuş kasayı yeni konuma taşır.
    /// Yeni konumda kasa yoksa ve eskisi varsa klasör olduğu gibi taşınır. Taşındıysa true.
    @discardableResult
    public static func migrateLegacyVault(to newRoot: URL = Vault.defaultLocation) -> Bool {
        guard ProcessInfo.processInfo.environment["MEKTUM_VAULT_PATH"] == nil else { return false }
        let fm = FileManager.default
        guard !fm.fileExists(atPath: newRoot.appendingPathComponent("vault.json").path) else { return false }
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        for legacyName in ["Hushbox", "GizliKasa"] {
            let legacyParent = base.appendingPathComponent(legacyName, isDirectory: true)
            let legacy = legacyParent.appendingPathComponent(".vault", isDirectory: true)
            guard fm.fileExists(atPath: legacy.appendingPathComponent("vault.json").path) else { continue }
            do {
                try fm.createDirectory(at: newRoot.deletingLastPathComponent(), withIntermediateDirectories: true)
                if fm.fileExists(atPath: newRoot.path) { try fm.removeItem(at: newRoot) } // boş kalıntı
                try fm.moveItem(at: legacy, to: newRoot)
                hideFromFinder(newRoot)
                // Eski üst klasör boş kaldıysa kaldır.
                if (try? fm.contentsOfDirectory(atPath: legacyParent.path))?.filter({ $0 != ".DS_Store" }).isEmpty == true {
                    try? fm.removeItem(at: legacyParent)
                }
                return true
            } catch { return false }
        }
        return false
    }

    public var exists: Bool { FileManager.default.fileExists(atPath: headerURL.path) }
    public var isUnlocked: Bool { lock.withLock { masterKey != nil } }

    // MARK: - Oluşturma / Açma / Kilitleme

    public func create(password: String, iterations: UInt32 = Crypto.defaultIterations) throws {
        guard !exists else { throw VaultError.vaultExists }
        let fm = FileManager.default
        try fm.createDirectory(at: blobsURL, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        Self.hideFromFinder(root)
        Self.excludeFromSpotlight(root)

        let salt = Crypto.randomBytes(Crypto.saltLength)
        let kek = try Crypto.deriveKey(password: password, salt: salt, iterations: iterations)
        let dek = SymmetricKey(size: .bits256)
        let wrapped = try Crypto.seal(dek.rawData, key: kek, aad: Self.headerAAD)
        let header = VaultHeader(version: 1, salt: salt, iterations: iterations, wrappedKey: wrapped)
        try Self.atomicWrite(try JSONEncoder().encode(header), to: headerURL)

        lock.withLock { masterKey = dek; items = []; folders = [] }
        try saveIndex()
    }

    public func unlock(password: String) throws {
        guard exists else { throw VaultError.vaultMissing }
        let header = try readHeader()
        let kek = try Crypto.deriveKey(password: password, salt: header.salt, iterations: header.iterations)
        let dekData: Data
        do { dekData = try Crypto.open(header.wrappedKey, key: kek, aad: Self.headerAAD) }
        catch { throw VaultError.wrongPassword }
        let dek = SymmetricKey(data: dekData)
        let loaded = try Self.loadIndex(at: indexURL, key: dek)
        lock.withLock { masterKey = dek; items = loaded.items; folders = loaded.folders }
    }

    /// Anahtarı ve meta verileri bellekten atar.
    public func lockVault() {
        lock.withLock { masterKey = nil; items = []; folders = [] }
    }

    public func changePassword(current: String, new: String) throws {
        let header = try readHeader()
        let oldKek = try Crypto.deriveKey(password: current, salt: header.salt, iterations: header.iterations)
        let dekData: Data
        do { dekData = try Crypto.open(header.wrappedKey, key: oldKek, aad: Self.headerAAD) }
        catch { throw VaultError.wrongPassword }
        let salt = Crypto.randomBytes(Crypto.saltLength)
        let newKek = try Crypto.deriveKey(password: new, salt: salt, iterations: header.iterations)
        let wrapped = try Crypto.seal(dekData, key: newKek, aad: Self.headerAAD)
        let newHeader = VaultHeader(version: header.version, salt: salt,
                                    iterations: header.iterations, wrappedKey: wrapped)
        try Self.atomicWrite(try JSONEncoder().encode(newHeader), to: headerURL)
    }

    // MARK: - Öğeler

    public func listItems() -> [VaultItem] {
        lock.withLock { items.sorted { $0.addedAt > $1.addedAt } }
    }

    /// Dosyayı şifreleyerek kasaya ekler. Düz içerik diske yazılmaz.
    @discardableResult
    public func importFile(at url: URL, folderID: UUID? = nil, tags: [String] = [],
                           progress: ((Double) -> Void)? = nil) throws -> VaultItem {
        guard isUnlocked else { throw VaultError.locked }
        let id = UUID()
        let fileKey = SymmetricKey(size: .bits256)
        let dest = blobURL(for: id)
        let size = try ChunkedCipher.encryptFile(at: url, to: dest, key: fileKey, fileID: id, progress: progress)
        let item = VaultItem(id: id, name: url.lastPathComponent, size: size,
                             addedAt: Date(), fileKey: fileKey.rawData,
                             folderID: folderID, tags: tags)
        lock.withLock { items.append(item) }
        do { try saveIndex() } catch {
            lock.withLock { items.removeAll { $0.id == id } }
            try? FileManager.default.removeItem(at: dest)
            throw error
        }
        return item
    }

    public func delete(_ item: VaultItem) throws {
        lock.withLock { items.removeAll { $0.id == item.id } }
        try saveIndex()
        let url = blobURL(for: item.id)
        // Silmeden önce üzerine rastgele veri yaz (APFS/SSD'de garanti değildir).
        if let h = FileHandle(forWritingAtPath: url.path) {
            let size = (try? h.seekToEnd()) ?? 0
            try? h.seek(toOffset: 0)
            var left = size
            while left > 0 {
                let n = Int(min(left, 1 << 20))
                try? h.write(contentsOf: Crypto.randomBytes(n))
                left -= UInt64(n)
            }
            try? h.close()
        }
        try? FileManager.default.removeItem(at: url)
    }

    public func rename(_ item: VaultItem, to newName: String) throws {
        lock.withLock {
            if let i = items.firstIndex(where: { $0.id == item.id }) { items[i].name = newName }
        }
        try saveIndex()
    }

    // MARK: - Klasörler ve etiketler

    public func listFolders() -> [VaultFolder] {
        lock.withLock { folders.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } }
    }

    @discardableResult
    public func createFolder(named name: String) throws -> VaultFolder {
        let folder = VaultFolder(id: UUID(), name: name, createdAt: Date())
        try mutate { $0.folders.append(folder) }
        return folder
    }

    public func renameFolder(_ id: UUID, to name: String) throws {
        try mutate { idx in
            if let i = idx.folders.firstIndex(where: { $0.id == id }) { idx.folders[i].name = name }
        }
    }

    /// Klasörü siler; içindeki dosyalar silinmez, köke taşınır.
    public func deleteFolder(_ id: UUID) throws {
        try mutate { idx in
            idx.folders.removeAll { $0.id == id }
            for i in idx.items.indices where idx.items[i].folderID == id { idx.items[i].folderID = nil }
        }
    }

    public func move(_ itemIDs: [UUID], to folderID: UUID?) throws {
        try mutate { idx in
            for i in idx.items.indices where itemIDs.contains(idx.items[i].id) { idx.items[i].folderID = folderID }
        }
    }

    public func setTags(_ tags: [String], for itemID: UUID) throws {
        let clean = Self.normalizeTags(tags)
        try mutate { idx in
            if let i = idx.items.firstIndex(where: { $0.id == itemID }) { idx.items[i].tags = clean }
        }
    }

    /// Kasadaki tüm etiketler, alfabetik.
    public func allTags() -> [String] {
        let set = lock.withLock { Set(items.flatMap(\.tags)) }
        return set.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    public static func normalizeTags(_ tags: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for t in tags {
            let trimmed = t.trimmingCharacters(in: .whitespacesAndNewlines)
            // "İ".lowercased() birleşik nokta (U+0307) üretir; "İş" ile "iş" aynı sayılsın.
            let key = trimmed.lowercased().replacingOccurrences(of: "\u{0307}", with: "")
            guard !trimmed.isEmpty, seen.insert(key).inserted else { continue }
            out.append(trimmed)
        }
        return out
    }

    /// Dizini atomik olarak değiştirir; kaydetme başarısız olursa bellekteki hali geri alır.
    private func mutate(_ change: (inout VaultIndex) -> Void) throws {
        guard isUnlocked else { throw VaultError.locked }
        let before: VaultIndex = lock.withLock {
            let old = VaultIndex(items: items, folders: folders)
            var new = old
            change(&new)
            items = new.items; folders = new.folders
            return old
        }
        do { try saveIndex() } catch {
            lock.withLock { items = before.items; folders = before.folders }
            throw error
        }
    }

    /// Rastgele erişimli, bellekte çözen okuyucu açar.
    public func reader(for item: VaultItem) throws -> EncryptedFileReader {
        guard isUnlocked else { throw VaultError.locked }
        return try EncryptedFileReader(url: blobURL(for: item.id),
                                       key: SymmetricKey(data: item.fileKey), fileID: item.id)
    }

    /// Dosyayı bilinçli olarak şifresiz şekilde dışa aktarır.
    public func export(_ item: VaultItem, to destination: URL) throws {
        let r = try reader(for: item)
        defer { r.close() }
        FileManager.default.createFile(atPath: destination.path, contents: nil)
        guard let out = FileHandle(forWritingAtPath: destination.path) else { throw VaultError.io("cannot write") }
        defer { try? out.close() }
        var offset: UInt64 = 0
        while offset < r.plainSize {
            let chunk = try r.read(offset: offset, length: r.chunkSize)
            try out.write(contentsOf: chunk)
            offset += UInt64(chunk.count)
        }
    }

    // MARK: - Yardımcılar

    private func blobURL(for id: UUID) -> URL {
        blobsURL.appendingPathComponent(id.uuidString.lowercased())
    }

    private func readHeader() throws -> VaultHeader {
        do { return try JSONDecoder().decode(VaultHeader.self, from: Data(contentsOf: headerURL)) }
        catch { throw VaultError.corrupted("vault.json") }
    }

    private func saveIndex() throws {
        let (key, snapshot): (SymmetricKey?, VaultIndex) = lock.withLock {
            (masterKey, VaultIndex(items: items, folders: folders))
        }
        guard let key else { throw VaultError.locked }
        var plain = try JSONEncoder().encode(snapshot)
        defer { plain.resetBytes(in: 0..<plain.count) }
        try Self.atomicWrite(try Crypto.seal(plain, key: key, aad: Self.indexAAD), to: indexURL)
    }

    private static func loadIndex(at url: URL, key: SymmetricKey) throws -> VaultIndex {
        guard let sealed = try? Data(contentsOf: url) else { return VaultIndex(items: [], folders: []) }
        var plain = try Crypto.open(sealed, key: key, aad: indexAAD)
        defer { plain.resetBytes(in: 0..<plain.count) }
        return try JSONDecoder().decode(VaultIndex.self, from: plain)
    }

    private static func atomicWrite(_ data: Data, to url: URL) throws {
        do {
            try data.write(to: url, options: [.atomic])
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch { throw VaultError.io(error.localizedDescription) }
    }

    /// Finder'da gizler (chflags hidden). Ayrıca klasör adı "." ile başlar.
    static func hideFromFinder(_ url: URL) {
        var u = url
        var values = URLResourceValues()
        values.isHidden = true
        try? u.setResourceValues(values)
        // Üst klasörü de gizle
        var parent = url.deletingLastPathComponent()
        try? parent.setResourceValues(values)
    }

    /// Spotlight'ın kasa klasörünü dizinlemesini engeller.
    /// (Time Machine yedeği açık bırakılır: içerik zaten şifreli.)
    static func excludeFromSpotlight(_ url: URL) {
        FileManager.default.createFile(atPath: url.appendingPathComponent(".metadata_never_index").path,
                                       contents: Data())
    }
}
