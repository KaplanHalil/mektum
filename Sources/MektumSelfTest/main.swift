import AVFoundation
import CryptoKit
import Foundation
import MektumCore

func tempDir() -> URL {
    let u = FileManager.default.temporaryDirectory.appendingPathComponent("gk-test-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
    return u
}

struct ChunkedCipherTests {
    func roundTripAndRandomAccess() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let plain = Crypto.randomBytes(10_000)
        let key = SymmetricKey(size: .bits256)
        let id = UUID()
        let enc = dir.appendingPathComponent("blob")
        try ChunkedCipher.encrypt(plain, key: key, fileID: id, chunkSize: 1000).write(to: enc)

        let r = try EncryptedFileReader(url: enc, key: key, fileID: id)
        check(r.plainSize == 10_000)
        check(try r.readAll() == plain)
        check(try r.read(offset: 950, length: 2100) == plain.subdata(in: 950..<3050))
        check(try r.read(offset: 9_990, length: 500) == plain.subdata(in: 9_990..<10_000))
        check(try r.read(offset: 20_000, length: 5).isEmpty)
    }

    func streamingEncryptMatches() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let plain = Crypto.randomBytes(3 * 1024 + 7)
        let src = dir.appendingPathComponent("src.bin")
        try plain.write(to: src)
        let key = SymmetricKey(size: .bits256)
        let id = UUID()
        let enc = dir.appendingPathComponent("enc")
        _ = try ChunkedCipher.encryptFile(at: src, to: enc, key: key, fileID: id, chunkSize: 1024)
        let encData = try Data(contentsOf: enc)
        check(encData.range(of: plain.prefix(64)) == nil) // düz veri yok
        check(try EncryptedFileReader(url: enc, key: key, fileID: id).readAll() == plain)
    }

    func emptyFile() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let key = SymmetricKey(size: .bits256)
        let id = UUID()
        let enc = dir.appendingPathComponent("e")
        try ChunkedCipher.encrypt(Data(), key: key, fileID: id).write(to: enc)
        check(try EncryptedFileReader(url: enc, key: key, fileID: id).readAll().isEmpty)
    }

    func tamperingDetected() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let key = SymmetricKey(size: .bits256)
        let id = UUID()
        var enc = try ChunkedCipher.encrypt(Crypto.randomBytes(5000), key: key, fileID: id, chunkSize: 1000)
        enc[ChunkedCipher.headerSize + 1500] ^= 0xFF
        let url = dir.appendingPathComponent("t")
        try enc.write(to: url)
        let r = try EncryptedFileReader(url: url, key: key, fileID: id)
        expectThrows(nil) { _ = try r.readAll() }

        // Yanlış anahtar
        let good = dir.appendingPathComponent("g")
        try ChunkedCipher.encrypt(Data("merhaba".utf8), key: key, fileID: id).write(to: good)
        let wrong = try EncryptedFileReader(url: good, key: SymmetricKey(size: .bits256), fileID: id)
        expectThrows(nil) { _ = try wrong.readAll() }
        // Başka dosya kimliği (parça takası)
        let swapped = try EncryptedFileReader(url: good, key: key, fileID: UUID())
        expectThrows(nil) { _ = try swapped.readAll() }
    }

    func truncationDetected() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let key = SymmetricKey(size: .bits256)
        let id = UUID()
        let enc = try ChunkedCipher.encrypt(Crypto.randomBytes(5000), key: key, fileID: id, chunkSize: 1000)
        let url = dir.appendingPathComponent("t")
        try enc.prefix(enc.count - (1000 + ChunkedCipher.overhead)).write(to: url)
        expectThrows(nil) { _ = try EncryptedFileReader(url: url, key: key, fileID: id) }
    }
}

struct VaultTests {
    func fullLifecycle() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let root = dir.appendingPathComponent(".vault")
        let vault = Vault(root: root)
        check(!vault.exists)
        try vault.create(password: "doğru-parola", iterations: 1000)
        check(vault.exists)

        let src = dir.appendingPathComponent("gizli belge.pdf")
        let content = Data("%PDF-1.4 çok gizli içerik".utf8)
        try content.write(to: src)
        let item = try vault.importFile(at: src)
        check(item.kind == .pdf)

        // Kasadaki hiçbir dosyada ne ad ne içerik düz halde olmamalı
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)!
        for case let f as URL in files {
            guard let d = try? Data(contentsOf: f) else { continue }
            check(d.range(of: Data("gizli belge".utf8)) == nil)
            check(d.range(of: Data("çok gizli".utf8)) == nil)
        }

        vault.lockVault()
        expectThrows(VaultError.locked) { _ = try vault.reader(for: item) }

        let v2 = Vault(root: root)
        expectThrows(VaultError.wrongPassword) { try v2.unlock(password: "yanlış") }
        try v2.unlock(password: "doğru-parola")
        check(v2.listItems().map(\.name) == ["gizli belge.pdf"])
        check(try v2.reader(for: v2.listItems()[0]).readAll() == content)

        try v2.changePassword(current: "doğru-parola", new: "yeni")
        let v3 = Vault(root: root)
        expectThrows(VaultError.wrongPassword) { try v3.unlock(password: "doğru-parola") }
        try v3.unlock(password: "yeni")
        check(try v3.reader(for: v3.listItems()[0]).readAll() == content)

        // Klasörler ve etiketler (eski formatlı dizin bu kasada açıldıktan sonra)
        let f = try v3.createFolder(named: "Videos")
        let itemID = v3.listItems()[0].id
        try v3.move([itemID], to: f.id)
        try v3.setTags(["İş", " gizli ", "iş", ""], for: itemID)
        check(v3.listItems()[0].tags == ["İş", "gizli"])
        check(v3.allTags() == ["gizli", "İş"] || v3.allTags() == ["İş", "gizli"])
        let v4 = Vault(root: root)
        try v4.unlock(password: "yeni")
        check(v4.listFolders().map(\.name) == ["Videos"])
        check(v4.listItems()[0].folderID == f.id)
        try v4.renameFolder(f.id, to: "Movies")
        try v4.deleteFolder(f.id)
        check(v4.listFolders().isEmpty)
        check(v4.listItems()[0].folderID == nil) // dosya silinmez, köke döner
        check(v4.listItems()[0].tags.count == 2)
        try v3.unlock(password: "yeni")

        try v3.delete(v3.listItems()[0])
        check(v3.listItems().isEmpty)
    }
}

nonisolated(unsafe) var failures = 0
nonisolated(unsafe) var checks = 0

func check(_ cond: @autoclosure () throws -> Bool, file: String = #fileID, line: Int = #line) {
    checks += 1
    do { if try !cond() { failures += 1; print("  BAŞARISIZ \(file):\(line)") } }
    catch { failures += 1; print("  HATA \(file):\(line): \(error)") }
}

func expectThrows(_ expected: VaultError?, file: String = #fileID, line: Int = #line, _ body: () throws -> Void) {
    checks += 1
    do { try body(); failures += 1; print("  HATA FIRLATILMADI \(file):\(line)") }
    catch let e as VaultError {
        if let expected, expected != e { failures += 1; print("  YANLIŞ HATA \(file):\(line): \(e)") }
    } catch { failures += 1; print("  BEKLENMEYEN HATA \(file):\(line): \(error)") }
}

func run(_ name: String, _ f: () throws -> Void) {
    let before = failures
    do { try f() } catch { failures += 1; print("  HATA: \(error)") }
    print(failures == before ? "✓ \(name)" : "✗ \(name)")
}

let c = ChunkedCipherTests()
run("parçalı şifreleme + rastgele erişim") { try c.roundTripAndRandomAccess() }
run("akış halinde dosya şifreleme") { try c.streamingEncryptMatches() }
run("boş dosya") { try c.emptyFile() }
run("kurcalama / yanlış anahtar tespiti") { try c.tamperingDetected() }
run("kırpma tespiti") { try c.truncationDetected() }
run("kasa yaşam döngüsü (parola, içe aktarma, kilit, parola değişimi, silme)") { try VaultTests().fullLifecycle() }

run("v0.1 dizin formatı ile geriye dönük uyumluluk") {
    let json = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"a.mp4","size":10,"addedAt":0,"fileKey":"AAAA"}"#
    let item = try JSONDecoder().decode(VaultItem.self, from: Data(json.utf8))
    check(item.folderID == nil && item.tags.isEmpty && item.name == "a.mp4")
}

run("metin çözme ve JSON biçimlendirme") {
    check(TextDecoding.decode(Data()) == .empty)
    check(TextDecoding.decode(Data([0x89, 0x50, 0x4E, 0x47, 0x00, 0x01])) == .binary)
    let json = "{\"b\":1,\"a\":[true,null],\"url\":\"x/y\",\"ş\":\"ğ\"}"
    check(TextDecoding.decode(Data(json.utf8)) == .text(json))
    // UTF-8 BOM, UTF-16 LE BOM ve BOM'suz UTF-16 LE
    check(TextDecoding.decode(Data([0xEF, 0xBB, 0xBF]) + Data(json.utf8)) == .text(json))
    check(TextDecoding.decode(Data([0xFF, 0xFE]) + json.data(using: .utf16LittleEndian)!) == .text(json))
    check(TextDecoding.decode(json.data(using: .utf16LittleEndian)!) == .text(json))
    let pretty = TextDecoding.prettyJSON(json)
    check(pretty?.contains("\n") == true && pretty?.contains("x/y") == true)
    check(pretty.map { $0.range(of: "\"a\"")!.lowerBound < $0.range(of: "\"b\"")!.lowerBound } == true)
    check(TextDecoding.prettyJSON("{bozuk") == nil)
    check(TextDecoding.prettyJSONLines("{\"a\":1}\n{\"b\":2}\n")?.contains("\"b\" : 2") == true)
    // .json/.jsonl her zaman metin olarak görüntülenir
    for name in ["a.json", "b.JSONL", "c.ndjson", "d.log", "e.yml"] {
        let item = try JSONDecoder().decode(VaultItem.self, from: Data(#"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"\#(name)","size":1,"addedAt":0,"fileKey":"AAAA"}"#.utf8))
        check(item.kind == .text)
    }
}

// Gerçek bir videoyu kasaya alıp şifreli akış üzerinden AVFoundation'a oynatılabilir mi diye sor.
let sampleVideo = URL(fileURLWithPath: "/System/Library/PrivateFrameworks/SiriSetup.framework/Versions/A/Resources/Siri Is Ready - 480 x 250.mp4")
if FileManager.default.fileExists(atPath: sampleVideo.path) {
    let dir = tempDir()
    let vault = Vault(root: dir.appendingPathComponent(".vault"))
    do {
        try vault.create(password: "test-parola", iterations: 1000)
        let item = try vault.importFile(at: sampleVideo)
        let loader = EncryptedAssetLoader(reader: try vault.reader(for: item), item: item)
        let (playable, duration, tracks) = try await loader.asset.load(.isPlayable, .duration, .tracks)
        let before = failures
        check(playable)
        check(duration.seconds > 0.5)
        check(tracks.contains { $0.mediaType == .video })
        print(failures == before ? "✓ şifreli akıştan video oynatma (\(String(format: "%.1f", duration.seconds)) sn, \(tracks.count) iz)" : "✗ şifreli akıştan video oynatma")
        loader.close()
    } catch { failures += 1; print("✗ şifreli akıştan video oynatma: \(error)") }
    try? FileManager.default.removeItem(at: dir)
}
print("\n\(checks) kontrol, \(failures) hata")
exit(failures == 0 ? 0 : 1)
