import CryptoKit
import Foundation

/// Wire compatibility with engine/sync_crypto.blood. Paths and deletions are
/// authenticated before Blood sees the listing, even when no body is fetched.
struct VaultCipher: Sendable {
    struct Entry: Codable, Equatable, Sendable {
        let id, version, meta: String
    }
    struct Seen: Codable, Sendable {
        let record: Entry
        let generation: UInt64
    }
    struct Listing: Decodable {
        let api: Int
        let files: [Entry]
    }
    struct Receipt: Decodable { let version: String }

    private static let failure = Notebook.Failure("Could not verify an encrypted record. Check the pairing and server.")
    static let wrongKey = Notebook.Failure("Missing or incorrect vault key. Pair again with the original Mac.")
    let scope: String
    private let names, headers, bodies: SymmetricKey

    init(vault: String, key: String, expected: String) throws {
        guard key.utf8.count == 64, key.utf8.allSatisfy(Self.hexDigit) else { throw Self.wrongKey }
        let bytes = Array(key.utf8)
        var raw = Data(capacity: 32)
        for i in stride(from: 0, to: 64, by: 2) {
            guard let byte = UInt8(String(decoding: bytes[i...i + 1], as: UTF8.self), radix: 16) else { throw Self.wrongKey }
            raw.append(byte)
        }
        let root = SymmetricKey(data: raw)
        func derive(_ label: String) -> SymmetricKey {
            HKDF<SHA256>.deriveKey(inputKeyMaterial: root, salt: Data("hematite-sync-v2/\(vault)".utf8),
                                   info: Data(label.utf8), outputByteCount: 32)
        }
        scope = derive("scope").withUnsafeBytes { Self.hex($0) }
        guard scope == expected else { throw Self.wrongKey }
        names = derive("names")
        headers = derive("metadata")
        bodies = derive("bodies")
    }

    private static func hexDigit(_ c: UInt8) -> Bool { (48...57).contains(c) || (97...102).contains(c) }
    private static func hex(_ bytes: some Sequence<UInt8>) -> String {
        let table = Array("0123456789abcdef".utf8)
        return String(decoding: bytes.flatMap { [table[Int($0 >> 4)], table[Int($0 & 15)]] }, as: UTF8.self)
    }
    private static func valid(_ path: String) -> Bool {
        path.hasSuffix(".md") && path.utf8.count <= 900 &&
        path.utf8.elementsEqual(path.precomposedStringWithCanonicalMapping.utf8) &&
        !path.utf8.contains { $0 < 32 || $0 == 127 || $0 == 92 } &&
        path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy {
            !$0.isEmpty && !$0.hasPrefix(".") && $0.utf8.count <= 255
        }
    }
    func name(_ path: String) -> String {
        Self.hex(HMAC<SHA256>.authenticationCode(for: Data(path.utf8), using: names))
    }
    private func seal(_ data: Data, with key: SymmetricKey, aad: String) throws -> Data {
        guard let combined = try AES.GCM.seal(data, using: key, authenticating: Data(aad.utf8)).combined else { throw Self.failure }
        return combined
    }
    private func open(_ data: Data, with key: SymmetricKey, aad: String) throws -> Data {
        guard let box = try? AES.GCM.SealedBox(combined: data),
              let plain = try? AES.GCM.open(box, using: key, authenticating: Data(aad.utf8))
        else { throw Self.failure }
        return plain
    }

    func prepare(_ step: SyncStep, data: Data, previous: Seen?) throws -> (Seen, Data) {
        guard Self.valid(step.path), (previous?.generation ?? 0) < 999_999_999_999,
              step.expect.isEmpty == (previous == nil) else { throw Self.failure }
        guard data.count <= 8_388_608, String(data: data, encoding: .utf8) != nil
        else { throw Notebook.Failure("Use a UTF-8 note up to 8 MiB.") }
        let id = name(step.path)
        let generation = (previous?.generation ?? 0) + 1
        let version = step.op == .retire ? "-" : step.local
        let fields = Data("\(generation)\n\(version)\n\(step.path)".utf8)
        let meta = try seal(fields, with: headers, aad: "\(scope)/\(id)").base64EncodedString()
        let body = try seal(data, with: bodies, aad: "\(scope)/\(id)/\(meta)")
        let entry = Entry(id: id, version: Notebook.version(body), meta: meta)
        return (Seen(record: entry, generation: generation), body)
    }

    func readListing(_ data: Data, previous: [String: Seen]) throws -> ([NoteVersion], [String: Seen]) {
        guard let listing = try? JSONDecoder().decode(Listing.self, from: data), listing.api == 2 else { throw Self.failure }
        var records = [String: Seen]()
        var files: [NoteVersion] = []
        for record in listing.files {
            guard record.id.utf8.count == 64, record.id.utf8.allSatisfy(Self.hexDigit),
                  record.version.utf8.count == 32, record.version.utf8.allSatisfy(Self.hexDigit),
                  record.meta.utf8.count <= 2048, let metadata = Data(base64Encoded: record.meta),
                  metadata.base64EncodedString() == record.meta else { throw Self.failure }
            let clear = try open(metadata, with: headers, aad: "\(scope)/\(record.id)")
            guard let text = String(data: clear, encoding: .utf8) else { throw Self.failure }
            let fields = text.components(separatedBy: "\n")
            guard fields.count == 3, let generation = UInt64(fields[0]), (1...999_999_999_999).contains(generation),
                  Self.valid(fields[2]), name(fields[2]) == record.id, records[fields[2]] == nil
            else { throw Self.failure }
            let path = fields[2]
            if let old = previous[path] {
                // A body repair can change the storage ETag. The authenticated header must match.
                guard generation > old.generation || (generation == old.generation && record.meta == old.record.meta)
                else { throw Self.failure }
            }
            let deleted = fields[1] == "-"
            guard deleted || (fields[1].utf8.count == 32 && fields[1].utf8.allSatisfy(Self.hexDigit)) else { throw Self.failure }
            var note = NoteVersion(path: path, version: deleted ? record.version : fields[1])
            note.deleted = deleted
            files.append(note)
            records[path] = Seen(record: record, generation: generation)
        }
        guard previous.keys.allSatisfy({ records[$0] != nil }) else {
            throw Notebook.Failure("Encrypted records are missing. Check the server and recover from a trusted copy.")
        }
        return (files, records)
    }

    func readBody(_ data: Data, record: Entry, version: String) throws -> Data {
        guard data.count <= 8_388_608 + 28 else { throw Self.failure }
        let text = try open(data, with: bodies, aad: "\(scope)/\(record.id)/\(record.meta)")
        guard Notebook.version(text) == version, String(data: text, encoding: .utf8) != nil else { throw Self.failure }
        return text
    }
}
