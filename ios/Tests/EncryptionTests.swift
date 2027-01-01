import Foundation
import Testing
@testable import Hematite

@Suite struct EncryptedSync {
    @Test func exchangesFilesWithBlood() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["HEMATITE_LAB"])
        let root = URL(fileURLWithPath: path)
        let url = root.appending(path: "encrypted-pairing.json")
        let p = try JSONDecoder().decode(Pairing.self, from: Data(contentsOf: url))
        var config = try SyncConfig(endpoint: p.endpoint, vault: p.vault)
        let access = try SyncAccess(p, config: &config)
        let cipher = try #require(try access.cipher(for: config))
        let configFile = String(decoding: try JSONEncoder().encode(config), as: UTF8.self)
        let containsSecret = configFile.contains(access.token) || configFile.contains(p.key ?? "")
        #expect(!containsSecret)
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let notes = try Notebook(root: folder.appending(path: "Vault"), removed: folder.appending(path: "Retired"))
        let state = folder.appending(path: "state.json")
        let phone = SyncClient(config: config, token: access.token, notebook: notes, state: state, cipher: cipher)
        try #require(await phone.sync().pulled.count == 14)
        #expect(await phone.sync().message == "Up to date")

        // A missing key never turns an encrypted client into a v1 uploader.
        let unkeyed = SyncClient(config: config, token: access.token, notebook: notes, state: state)
        #expect(await unkeyed.sync().state == .setup)
        var wrong = p
        wrong.key = String(repeating: "0", count: 64)
        #expect(throws: Notebook.Failure.self) { _ = try SyncAccess(wrong, config: &config) }

        let edit = "Reference/Hydrophone.md"
        try await notes.save(edit, "Changed on iPhone", expected: notes.read(edit))
        try await notes.delete("Expeditions/Black Lake.md")
        let new = try await notes.create("Private/Åland 50% #2")
        try await notes.save(new, "From CryptoKit", expected: notes.read(new))
        let sent = await phone.sync()
        #expect(sent.state == .ok)
        #expect(Set(sent.pushed) == [new, edit])
        #expect(sent.retired == ["Expeditions/Black Lake.md"])
        let again = SyncClient(config: config, token: access.token, notebook: notes, state: state, cipher: cipher)
        #expect(await again.sync().message == "Up to date")
    }
}
