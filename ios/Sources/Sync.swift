import Foundation
import Security

/// Setup text shared by `hematite sync pair`, the Paste button and a
/// hematite-setup.json file dropped into the app's folder.
struct Pairing: Codable {
    var endpoint: String
    var vault: String
    var token: String
    var encryption: String?
    var key: String?
    var authorization: String?
}
/// The scope is public. Credentials live in the device-only Keychain.
struct SyncConfig: Codable, Equatable {
    var endpoint: URL
    var vault: String
    var device = "iPhone"
    var encryption: String?
    var owner: String { endpoint.absoluteString + (encryption.map { "|" + $0 } ?? "") }
    /// The folder in the app. Differs from the vault when that name belongs to another server.
    var folder: String?

    init(endpoint: String, vault: String) throws {
        let text = endpoint.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: ["/"])
        guard let url = URL(string: text), let host = url.host(), url.user() == nil, url.query() == nil, url.fragment() == nil,
              url.scheme == "https" || (url.scheme == "http" && ["127.0.0.1", "localhost"].contains(host))
        else { throw Notebook.Failure("Use an https:// server address.") }
        guard vault.wholeMatch(of: /[a-z0-9][a-z0-9-]{0,62}/) != nil
        else { throw Notebook.Failure("Vault names use lowercase letters, digits and dashes.") }
        self.endpoint = url
        self.vault = vault
    }
}
struct SyncReport: Codable, Equatable {
    enum State: String, Codable { case never, ok, pending, attention, offline, setup, held, error }
    struct Issue: Codable, Equatable, Hashable {
        var path: String
        var message: String
    }
    var state = State.never
    var message = "Not synced yet"
    var at: Date?
    var pulled: [String] = []
    var pushed: [String] = []
    var erased: [String] = []
    var retired: [String] = []
    var conflicts: [String] = []
    var issues: [Issue] = []
    var milliseconds = 0
}

/// Carries out the plan made by Blood. The same protocol as engine/sync.blood.
actor SyncClient {
    private struct Memory: Codable {
        var pairing = ""
        var base: [String: String] = [:]
        var etag = ""
        var remote: [NoteVersion] = []
        var records: [String: VaultCipher.Seen]?
        /// Versions being written here. After a crash, a note that holds one counts as agreed.
        var arriving: [String: String]? = nil
    }
    private struct Listing: Decodable { let files: [NoteVersion] }
    private struct Stop: Error {
        let state: SyncReport.State
        let message: String
    }
    /// The token must never follow a redirect to another host.
    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_: URLSession, task _: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse,
                        newRequest _: URLRequest) async -> URLRequest? { nil }
    }

    private let config: SyncConfig
    private let token: String
    private let cipher: VaultCipher?
    private let notebook: Notebook
    private let file: URL
    private let session: URLSession
    private var memory: Memory

    init(config: SyncConfig, token: String, notebook: Notebook, state: URL, cipher: VaultCipher? = nil) {
        self.cipher = cipher
        self.config = config
        self.token = token
        self.notebook = notebook
        file = state
        let setup = URLSessionConfiguration.ephemeral
        setup.timeoutIntervalForRequest = 15
        setup.httpMaximumConnectionsPerHost = 8
        setup.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: setup, delegate: NoRedirects(), delegateQueue: nil)
        let pairing = "\(config.owner)|\(config.vault)|\(notebook.root.lastPathComponent)"
        let saved = (try? Data(contentsOf: state)).flatMap { try? JSONDecoder().decode(Memory.self, from: $0) }
        memory = saved?.pairing == pairing ? saved! : Memory(pairing: pairing)
    }

    private var running: Task<SyncReport, Never>?

    /// Callers that arrive during a run share its result.
    func sync(allowDeletes: Bool = false) async -> SyncReport {
        if let running { return await running.value }
        let task = Task { await run(allowDeletes) }
        running = task
        let report = await task.value
        running = nil
        return report
    }

    private func run(_ allowDeletes: Bool) async -> SyncReport {
        let clock = ContinuousClock.now
        var r = SyncReport(state: .ok)
        do {
            guard config.encryption == cipher?.scope else { throw Stop(state: .setup, message: VaultCipher.wrongKey.localizedDescription) }
            var again = true
            for _ in 0..<4 where again { again = try await round(allowDeletes, &r) }
            let n = r.pulled.count + r.pushed.count + r.erased.count + r.retired.count
            if again { r.state = .pending; r.message = "Notes kept changing. Sync again." }
            else if !r.issues.isEmpty { r.state = .attention; r.message = "\(Self.count(r.issues.count, "note")) not synced" }
            else { r.message = n + r.conflicts.count == 0 ? "Up to date" : "Synced \(Self.count(n + r.conflicts.count, "change"))" }
        } catch let stop as Stop {
            r.state = stop.state
            r.message = stop.message
        } catch {
            r.state = .error
            r.message = error.localizedDescription
        }
        r.at = .now
        let spent = ContinuousClock.now - clock
        r.milliseconds = Int(spent / .milliseconds(1))
        return r
    }

    private func round(_ allowDeletes: Bool, _ r: inout SyncReport) async throws -> Bool {
        try await fetchListing()
        let here = try await notebook.versions()
        for n in here where memory.arriving?[n.path] == n.version { memory.base[n.path] = n.version }
        memory.arriving = nil
        let base = memory.base.map { NoteVersion(path: $0.key, version: $0.value) }
        let input = SyncInput(base: base, local: here, remote: memory.remote, device: config.device)
        let plan = try await notebook.plan(input)
        if plan.risky && !allowDeletes {
            throw Stop(state: .held, message: "This would delete most of the notes. Nothing was changed.")
        }
        memory.base = Dictionary(plan.base.map { ($0.path, $0.version) }, uniquingKeysWith: { $1 })
        r.issues = plan.steps.filter { $0.op == .blocked }.map { .init(path: $0.path, message: $0.message) }
        var again = false
        let work = plan.steps.filter { $0.op != .blocked }
        // Groups save progress, so an interrupted first sync resumes.
        for start in stride(from: 0, to: work.count, by: 64) {
            let group = work[start..<min(start + 64, work.count)]
            let arriving = group.filter { $0.op == .pull || $0.op == .conflict }
            if !arriving.isEmpty {
                memory.arriving = Dictionary(arriving.map { ($0.path, $0.remote) }, uniquingKeysWith: { $1 })
                try save()
            }
            let done = await withTaskGroup(of: (SyncStep, Outcome).self) { tasks in
                for step in group { tasks.addTask { (step, await self.carryOut(step)) } }
                var all: [(SyncStep, Outcome)] = []
                for await one in tasks { all.append(one) }
                return all
            }
            for (step, outcome) in done.sorted(by: { $0.0.path < $1.0.path }) {
                switch outcome {
                case .moved: again = true
                case .failed(let message): r.issues.append(.init(path: step.path, message: message))
                case .done(let uploaded):
                    if let uploaded {
                        memory.records?[step.path] = uploaded
                        memory.etag = ""
                    }
                    switch step.op {
                    case .push: memory.base[step.path] = step.local; r.pushed.append(step.path)
                    case .retire: memory.base[step.path] = nil; r.retired.append(step.path)
                    case .erase: memory.base[step.path] = nil; r.erased.append(step.path)
                    case .pull: memory.base[step.path] = step.remote; r.pulled.append(step.path)
                    case .conflict: memory.base[step.path] = step.remote; r.conflicts.append(step.copy); again = true
                    case .blocked: break
                    }
                }
            }
            memory.arriving = nil
            try save()
        }
        if work.isEmpty { try save() }
        return again
    }
    private static func count(_ n: Int, _ noun: String) -> String { "\(n) \(noun)\(n == 1 ? "" : "s")" }
    private func save() throws { try JSONEncoder().encode(memory).write(to: file, options: .atomic) }

    private enum Outcome {
        case done(VaultCipher.Seen? = nil)
        case moved // changed on either side since the plan was made
        case failed(String)
    }
    private func carryOut(_ s: SyncStep) async -> Outcome {
        do {
            if s.op == .erase { return try await notebook.erase(s.path, s.local) ? .done() : .moved }
            let previous = memory.records?[s.path]
            var request = request(cipher?.name(s.path) ?? s.path)
            var upload: VaultCipher.Seen?
            var body: Data?
            if s.op == .push || s.op == .retire {
                var plain = Data()
                if s.op == .push {
                    guard let data = try? await notebook.data(s.path), Notebook.version(data) == s.local else { return .moved }
                    plain = data
                }
                let match = cipher == nil ? s.expect : (previous?.record.version ?? "")
                if match.isEmpty { request.setValue("*", forHTTPHeaderField: "If-None-Match") }
                else { request.setValue("\"\(match)\"", forHTTPHeaderField: "If-Match") }
                if let cipher {
                    let sealed = try cipher.prepare(s, data: plain, previous: previous)
                    request.httpMethod = "PUT"
                    request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
                    request.setValue(sealed.0.record.meta, forHTTPHeaderField: "Hematite-Meta")
                    (upload, body) = sealed
                } else if s.op == .push {
                    request.httpMethod = "PUT"
                    request.setValue(s.local, forHTTPHeaderField: "Hematite-Version")
                    body = plain
                } else { request.httpMethod = "DELETE" }
            }
            let (bytes, reply) = if let body { try await session.upload(for: request, from: body) } else { try await session.data(for: request) }
            switch (reply as? HTTPURLResponse)?.statusCode ?? 0 {
            case 200: break
            case 404, 412: return .moved
            case 413: return .failed("Notes stop at 8 MiB.")
            case 400, 415: return .failed("The server refused this name or text.")
            case let code: return .failed("The server answered \(code). The next sync tries again.")
            }
            if let upload {
                guard let receipt = try? JSONDecoder().decode(VaultCipher.Receipt.self, from: bytes),
                      receipt.version == upload.record.version else { return .failed("Could not verify the upload.") }
                return .done(upload)
            }
            if s.op == .push || s.op == .retire { return .done() }
            let data: Data
            if let cipher {
                guard let previous else { return .failed("Missing encrypted metadata.") }
                let etag = (reply as? HTTPURLResponse)?.value(forHTTPHeaderField: "ETag")?.replacing("W/", with: "").replacing("\"", with: "")
                if let etag, etag != previous.record.version { return .moved }
                data = try cipher.readBody(bytes, record: previous.record, version: s.remote)
            } else {
                guard Notebook.version(bytes) == s.remote else { return .moved }
                data = bytes
            }
            if s.op == .conflict {
                guard let mine = try? await notebook.data(s.path), Notebook.version(mine) == s.local else { return .moved }
                if await !notebook.holds(s.copy, s.local), try await !notebook.settle(s.copy, mine, over: "") {
                    return .failed("Could not keep both versions. Your text is untouched.")
                }
            }
            return try await notebook.settle(s.path, data, over: s.local) ? .done() : .moved
        } catch is URLError {
            return .failed("The connection dropped. The next sync tries again.")
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    private func request(_ path: String?) -> URLRequest {
        var text = if let cipher { "\(config.endpoint)/v2/\(cipher.scope)" } else { "\(config.endpoint)/v1/\(config.vault)" }
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        for part in path?.split(separator: "/") ?? [] { text += "/" + (part.addingPercentEncoding(withAllowedCharacters: plain) ?? "") }
        var r = URLRequest(url: URL(string: text)!)
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return r
    }
    private func fetchListing() async throws {
        var r = request(nil)
        if !memory.etag.isEmpty { r.setValue("\"\(memory.etag)\"", forHTTPHeaderField: "If-None-Match") }
        let data: Data, reply: HTTPURLResponse
        do {
            let got = try await session.data(for: r)
            (data, reply) = (got.0, got.1 as! HTTPURLResponse)
        } catch {
            throw Stop(state: .offline, message: "Offline. Edits are saved here.")
        }
        switch reply.statusCode {
        case 304 where !memory.etag.isEmpty: return
        case 200: break
        case 401: throw Stop(state: .setup, message: "The server rejected the token")
        case let code: throw Stop(state: .error, message: "The server answered \(code)")
        }
        if let cipher {
            let listing = try cipher.readListing(data, previous: memory.records ?? [:])
            memory.remote = listing.0
            memory.records = listing.1
        } else {
            guard let listing = try? JSONDecoder().decode(Listing.self, from: data)
            else { throw Stop(state: .error, message: "This is not a Hematite sync server") }
            memory.remote = listing.files
        }
        memory.etag = (reply.value(forHTTPHeaderField: "ETag") ?? "").replacing("W/", with: "").replacing("\"", with: "")
    }
}

/// This device only, and never in a backup.
enum Secret {
    private static func query(_ account: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "io.1ar.hematite.sync", kSecAttrAccount: account]
    }
    static func save(_ token: String?, account: String = "token") throws {
        let query = query(account)
        let removed = SecItemDelete(query as CFDictionary)
        guard removed == errSecSuccess || removed == errSecItemNotFound else { throw Notebook.Failure("Cannot update the Keychain.") }
        guard let token else { return }
        var item = query
        item[kSecValueData] = Data(token.utf8)
        item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        if status != errSecSuccess { throw Notebook.Failure("The Keychain refused the token (\(status)).") }
    }
    static func load(account: String = "token") -> String? {
        var item = query(account)
        item[kSecReturnData] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(item as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}
