import Foundation

/// Helpers for showing text-like vault items (JSON, logs, CSV…) entirely in memory.
public enum TextDecoding {
    public enum Result: Equatable {
        case empty
        case binary
        case text(String)
    }

    /// Decodes bytes as text, honouring UTF-8/16/32 byte order marks.
    /// Falls back to Windows-1254 (Turkish) and Latin-1 for legacy files.
    /// Returns `.binary` when the data clearly isn't text.
    public static func decode(_ data: Data) -> Result {
        if data.isEmpty { return .empty }
        let bytes = [UInt8](data.prefix(4))
        func has(_ bom: [UInt8]) -> Bool { bytes.count >= bom.count && Array(bytes.prefix(bom.count)) == bom }

        if has([0x00, 0x00, 0xFE, 0xFF]), let s = String(data: data, encoding: .utf32BigEndian) {
            return .text(strip(s))
        }
        if has([0xFF, 0xFE, 0x00, 0x00]), let s = String(data: data, encoding: .utf32LittleEndian) {
            return .text(strip(s))
        }
        if has([0xEF, 0xBB, 0xBF]), let s = String(data: data.dropFirst(3), encoding: .utf8) { return .text(s) }
        if has([0xFE, 0xFF]), let s = String(data: data, encoding: .utf16BigEndian) { return .text(strip(s)) }
        if has([0xFF, 0xFE]), let s = String(data: data, encoding: .utf16LittleEndian) { return .text(strip(s)) }

        // UTF-16 without BOM: every other byte is zero in mostly-ASCII text.
        let sample = data.prefix(4096)
        let zeros = sample.filter { $0 == 0 }.count
        if zeros > sample.count / 3 {
            let evenZeros = stride(from: 0, to: sample.count, by: 2).filter { sample[sample.startIndex + $0] == 0 }.count
            let enc: String.Encoding = evenZeros > zeros / 2 ? .utf16BigEndian : .utf16LittleEndian
            if let s = String(data: data, encoding: enc) { return .text(s) }
            return .binary
        }
        if zeros > 0 { return .binary }

        if let s = String(data: data, encoding: .utf8) { return .text(s) }
        if let s = String(data: data, encoding: .windowsCP1254) { return .text(s) }
        if let s = String(data: data, encoding: .isoLatin1) { return .text(s) }
        return .binary
    }

    private static func strip(_ s: String) -> String {
        s.hasPrefix("\u{FEFF}") ? String(s.dropFirst()) : s
    }

    /// Pretty-prints JSON (keys sorted for a stable view). Returns nil if the text isn't valid JSON.
    public static func prettyJSON(_ text: String) -> String? {
        guard let data = text.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
              let out = try? JSONSerialization.data(withJSONObject: obj,
                                                    options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed])
        else { return nil }
        return String(decoding: out, as: UTF8.self)
    }

    /// JSON Lines / NDJSON: pretty-prints each line separately.
    public static func prettyJSONLines(_ text: String) -> String? {
        let lines = text.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard !lines.isEmpty else { return nil }
        var out: [String] = []
        for line in lines {
            guard let p = prettyJSON(line) else { return nil }
            out.append(p)
        }
        return out.joined(separator: "\n\n")
    }
}
