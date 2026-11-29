import CommonCrypto
import CryptoKit
import Foundation

public enum VaultError: Error, LocalizedError, Equatable {
    case wrongPassword
    case corrupted(String)
    case notFound
    case io(String)
    case vaultExists
    case vaultMissing
    case locked

    public var errorDescription: String? {
        switch self {
        case .wrongPassword: return "Incorrect password."
        case .corrupted(let s): return "Data is corrupted or has been tampered with: \(s)"
        case .notFound: return "Item not found."
        case .io(let s): return "File error: \(s)"
        case .vaultExists: return "A vault already exists."
        case .vaultMissing: return "Vault not found."
        case .locked: return "The vault is locked."
        }
    }
}

/// Düşük seviye kriptografik yardımcılar.
public enum Crypto {
    public static let keyLength = 32 // AES-256
    public static let saltLength = 16
    public static let defaultIterations: UInt32 = 600_000

    /// Rastgele bayt üretir (SecRandom tabanlı).
    public static func randomBytes(_ count: Int) -> Data {
        var data = Data(count: count)
        let status = data.withUnsafeMutableBytes {
            SecRandomCopyBytes(kSecRandomDefault, count, $0.baseAddress!)
        }
        precondition(status == errSecSuccess, "SecRandomCopyBytes failed")
        return data
    }

    /// PBKDF2-HMAC-SHA256 ile paroladan 256-bit anahtar türetir.
    public static func deriveKey(password: String, salt: Data, iterations: UInt32) throws -> SymmetricKey {
        var derived = Data(count: keyLength)
        let pwBytes = Array(password.utf8)
        let status: Int32 = derived.withUnsafeMutableBytes { out in
            salt.withUnsafeBytes { saltPtr in
                pwBytes.withUnsafeBufferPointer { pw in
                    pw.baseAddress!.withMemoryRebound(to: Int8.self, capacity: pw.count) { pwPtr in
                        CCKeyDerivationPBKDF(
                            CCPBKDFAlgorithm(kCCPBKDF2),
                            pwPtr, pw.count,
                            saltPtr.bindMemory(to: UInt8.self).baseAddress!, salt.count,
                            CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                            iterations,
                            out.bindMemory(to: UInt8.self).baseAddress!, keyLength)
                    }
                }
            }
        }
        guard status == kCCSuccess else { throw VaultError.corrupted("PBKDF2 error \(status)") }
        defer { derived.resetBytes(in: 0..<derived.count) }
        return SymmetricKey(data: derived)
    }

    /// AES-256-GCM ile şifreler. Çıktı: nonce(12) | şifreli metin | etiket(16)
    public static func seal(_ plaintext: Data, key: SymmetricKey, aad: Data = Data()) throws -> Data {
        let box = try AES.GCM.seal(plaintext, using: key, authenticating: aad)
        guard let combined = box.combined else { throw VaultError.corrupted("no GCM output") }
        return combined
    }

    public static func open(_ combined: Data, key: SymmetricKey, aad: Data = Data()) throws -> Data {
        do {
            let box = try AES.GCM.SealedBox(combined: combined)
            return try AES.GCM.open(box, using: key, authenticating: aad)
        } catch {
            throw VaultError.corrupted("authentication failed")
        }
    }
}

extension SymmetricKey {
    var rawData: Data { withUnsafeBytes { Data($0) } }
}
