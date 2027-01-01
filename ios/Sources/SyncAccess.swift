import Foundation

/// A v1 app only knows the "token" account. Never put an encrypted pairing
/// there, so launching an older build cannot upload the same notes in clear.
struct SyncAccess: Codable, Sendable {
    let token: String
    let key: String?

    init(_ pairing: Pairing, config: inout SyncConfig) throws {
        if let scope = pairing.encryption, !scope.isEmpty {
            guard pairing.token.isEmpty, let secret = pairing.key, let auth = pairing.authorization else {
                throw VaultCipher.wrongKey
            }
            config.encryption = scope
            token = auth
            key = secret
        } else {
            guard (pairing.key ?? "").isEmpty, (pairing.authorization ?? "").isEmpty else { throw VaultCipher.wrongKey }
            token = pairing.token.trimmingCharacters(in: .whitespacesAndNewlines)
            key = nil
        }
        guard (32...512).contains(token.utf8.count),
              token.utf8.allSatisfy({ (33...126).contains($0) && $0 != 34 && $0 != 92 })
        else { throw Notebook.Failure("Use the token from the Mac setup.") }
        _ = try cipher(for: config)
    }

    func cipher(for config: SyncConfig) throws -> VaultCipher? {
        if let key, let scope = config.encryption { return try VaultCipher(vault: config.vault, key: key, expected: scope) }
        guard config.encryption == nil && key == nil else { throw VaultCipher.wrongKey }
        return nil
    }

    func save() throws {
        if key == nil { try Secret.save(token) }
        else { try Secret.save(String(decoding: JSONEncoder().encode(self), as: UTF8.self), account: "encrypted") }
    }

    static func load(for config: SyncConfig) throws -> Self {
        if config.encryption != nil {
            guard let text = Secret.load(account: "encrypted"), let value = try? JSONDecoder().decode(Self.self, from: Data(text.utf8))
            else { throw VaultCipher.wrongKey }
            return value
        }
        guard let token = Secret.load() else { throw Notebook.Failure("Missing sync token. Pair again with the Mac.") }
        var check = config
        return try Self(Pairing(endpoint: config.endpoint.absoluteString, vault: config.vault, token: token), config: &check)
    }

    static func clear() throws {
        try Secret.save(nil)
        try Secret.save(nil, account: "encrypted")
    }
}
