import CryptoKit
import Foundation

/// Parçalı (chunk) şifreli dosya formatı.
///
/// Başlık (24 bayt):
///   magic "GKV1" (4) | chunkSize UInt32 LE (4) | plainSize UInt64 LE (8) | reserved (8)
/// Ardından her parça için:
///   nonce (12) | şifreli veri (<= chunkSize) | GCM etiketi (16)
/// Son parça hariç tüm parçalar tam chunkSize boyutundadır; böylece i. parçanın
/// konumu doğrudan hesaplanabilir (rastgele erişim / videoda sarma).
///
/// AAD = fileID (16) | parça sırası UInt64 LE | sonParça (1)
public enum ChunkedCipher {
    public static let magic = Data("GKV1".utf8)
    public static let headerSize = 24
    public static let overhead = 12 + 16
    public static let defaultChunkSize = 1 << 20 // 1 MiB

    static func aad(fileID: UUID, index: UInt64, isLast: Bool) -> Data {
        var d = withUnsafeBytes(of: fileID.uuid) { Data($0) }
        withUnsafeBytes(of: index.littleEndian) { d.append(contentsOf: $0) }
        d.append(isLast ? 1 : 0)
        return d
    }

    static func chunkCount(plainSize: UInt64, chunkSize: Int) -> UInt64 {
        // Boş dosya için de bir (boş) son parça yazılır -> kırpma tespiti.
        plainSize == 0 ? 1 : (plainSize + UInt64(chunkSize) - 1) / UInt64(chunkSize)
    }

    /// `source` dosyasını akış halinde okuyup `destination`a şifreli yazar.
    /// Düz içerik hiçbir zaman tamamen belleğe alınmaz.
    public static func encryptFile(
        at source: URL, to destination: URL, key: SymmetricKey, fileID: UUID,
        chunkSize: Int = defaultChunkSize, progress: ((Double) -> Void)? = nil
    ) throws -> UInt64 {
        let attrs = try FileManager.default.attributesOfItem(atPath: source.path)
        let plainSize = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        guard let input = FileHandle(forReadingAtPath: source.path) else {
            throw VaultError.io("cannot read \(source.lastPathComponent)")
        }
        defer { try? input.close() }

        FileManager.default.createFile(atPath: destination.path, contents: nil,
                                       attributes: [.posixPermissions: 0o600])
        guard let output = FileHandle(forWritingAtPath: destination.path) else {
            throw VaultError.io("cannot write")
        }
        var success = false
        defer {
            try? output.close()
            if !success { try? FileManager.default.removeItem(at: destination) }
        }

        try output.write(contentsOf: header(chunkSize: chunkSize, plainSize: plainSize))
        let total = chunkCount(plainSize: plainSize, chunkSize: chunkSize)
        var index: UInt64 = 0
        var written: UInt64 = 0
        while index < total {
            let remaining = plainSize - written
            let want = Int(min(UInt64(chunkSize), remaining))
            var chunk = try autoreleasepool { try input.read(upToCount: want) ?? Data() }
            guard chunk.count == want else { throw VaultError.io("file changed size while reading") }
            let isLast = index == total - 1
            let sealed = try Crypto.seal(chunk, key: key, aad: aad(fileID: fileID, index: index, isLast: isLast))
            chunk.resetBytes(in: 0..<chunk.count)
            try output.write(contentsOf: sealed)
            written += UInt64(want)
            index += 1
            progress?(plainSize == 0 ? 1 : Double(written) / Double(plainSize))
        }
        try output.synchronize()
        success = true
        return plainSize
    }

    /// Bellekteki veriyi şifreler (küçük veriler / testler için).
    public static func encrypt(_ data: Data, key: SymmetricKey, fileID: UUID,
                               chunkSize: Int = defaultChunkSize) throws -> Data {
        var out = header(chunkSize: chunkSize, plainSize: UInt64(data.count))
        let total = chunkCount(plainSize: UInt64(data.count), chunkSize: chunkSize)
        for i in 0..<total {
            let start = Int(i) * chunkSize
            let end = min(start + chunkSize, data.count)
            let part = data.subdata(in: start..<end)
            out.append(try Crypto.seal(part, key: key, aad: aad(fileID: fileID, index: i, isLast: i == total - 1)))
        }
        return out
    }

    static func header(chunkSize: Int, plainSize: UInt64) -> Data {
        var h = magic
        withUnsafeBytes(of: UInt32(chunkSize).littleEndian) { h.append(contentsOf: $0) }
        withUnsafeBytes(of: plainSize.littleEndian) { h.append(contentsOf: $0) }
        h.append(Data(count: 8))
        return h
    }
}

/// Şifreli dosyadan rastgele erişimle bayt aralığı okur. Yalnızca istenen
/// parçalar çözülür. Küçük bir LRU önbellek (varsayılan 4 parça) tutar.
public final class EncryptedFileReader: @unchecked Sendable {
    public let plainSize: UInt64
    public let chunkSize: Int
    private let handle: FileHandle
    private let key: SymmetricKey
    private let fileID: UUID
    private let chunkTotal: UInt64
    private let lock = NSLock()
    private var cache: [(UInt64, Data)] = []
    private let cacheLimit: Int
    private var closed = false

    public init(url: URL, key: SymmetricKey, fileID: UUID, cacheChunks: Int = 4) throws {
        guard let h = FileHandle(forReadingAtPath: url.path) else { throw VaultError.notFound }
        handle = h
        self.key = key
        self.fileID = fileID
        cacheLimit = cacheChunks
        guard let head = try h.read(upToCount: ChunkedCipher.headerSize),
              head.count == ChunkedCipher.headerSize,
              head.prefix(4) == ChunkedCipher.magic
        else { try? h.close(); throw VaultError.corrupted("invalid header") }
        chunkSize = Int(head.subdata(in: 4..<8).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.littleEndian)
        plainSize = head.subdata(in: 8..<16).withUnsafeBytes { $0.loadUnaligned(as: UInt64.self) }.littleEndian
        guard chunkSize > 0 else { try? h.close(); throw VaultError.corrupted("invalid chunk size") }
        chunkTotal = ChunkedCipher.chunkCount(plainSize: plainSize, chunkSize: chunkSize)

        // Dosya boyutu beklenenle uyuşmalı (kırpma/ekleme tespiti).
        let expected = UInt64(ChunkedCipher.headerSize) + chunkTotal * UInt64(ChunkedCipher.overhead) + plainSize
        let actual = try h.seekToEnd()
        guard actual == expected else { try? h.close(); throw VaultError.corrupted("file size mismatch") }
    }

    deinit { close() }

    public func close() {
        lock.lock(); defer { lock.unlock() }
        guard !closed else { return }
        closed = true
        try? handle.close()
        wipeCache()
    }

    private func wipeCache() {
        for i in cache.indices { cache[i].1.resetBytes(in: 0..<cache[i].1.count) }
        cache.removeAll()
    }

    private func chunk(_ index: UInt64) throws -> Data {
        if let hit = cache.firstIndex(where: { $0.0 == index }) {
            let item = cache.remove(at: hit)
            cache.append(item)
            return item.1
        }
        let isLast = index == chunkTotal - 1
        let plainLen = isLast ? Int(plainSize - index * UInt64(chunkSize)) : chunkSize
        let offset = UInt64(ChunkedCipher.headerSize) + index * UInt64(chunkSize + ChunkedCipher.overhead)
        try handle.seek(toOffset: offset)
        guard let sealed = try handle.read(upToCount: plainLen + ChunkedCipher.overhead),
              sealed.count == plainLen + ChunkedCipher.overhead
        else { throw VaultError.corrupted("missing chunk") }
        let plain = try Crypto.open(sealed, key: key,
                                    aad: ChunkedCipher.aad(fileID: fileID, index: index, isLast: isLast))
        cache.append((index, plain))
        if cache.count > cacheLimit {
            var old = cache.removeFirst().1
            old.resetBytes(in: 0..<old.count)
        }
        return plain
    }

    /// [offset, offset+length) aralığını çözülmüş olarak döndürür.
    public func read(offset: UInt64, length: Int) throws -> Data {
        lock.lock(); defer { lock.unlock() }
        guard !closed else { throw VaultError.locked }
        guard offset < plainSize, length > 0 else { return Data() }
        let end = min(offset + UInt64(length), plainSize)
        var result = Data(capacity: Int(end - offset))
        var pos = offset
        while pos < end {
            let idx = pos / UInt64(chunkSize)
            let c = try chunk(idx)
            let start = Int(pos - idx * UInt64(chunkSize))
            let take = min(c.count - start, Int(end - pos))
            result.append(c.subdata(in: start..<(start + take)))
            pos += UInt64(take)
        }
        return result
    }

    /// Tüm içeriği çözer (PDF/resim gibi küçük dosyalar için).
    public func readAll() throws -> Data {
        try read(offset: 0, length: Int(plainSize))
    }
}
