import CryptoKit
import Foundation

/// One folder of Markdown files and its index. Everything that touches the
/// files goes through here, so an edit and a sync never interleave.
actor Notebook {
    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }
    private struct Seen: Equatable {
        var modified: Date
        var size: Int
        var version: String
    }

    nonisolated let root: URL
    private let removed: URL
    private let core = Core()
    private var seen: [String: Seen] = [:]

    init(root: URL, removed: URL) throws {
        self.root = root.resolvingSymlinksInPath()
        self.removed = removed
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    static func version(_ data: Data) -> String {
        Insecure.MD5.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Brings the index in line with the folder. Only changed files are read.
    @discardableResult
    func refresh() throws -> Bool {
        var now: [String: Seen] = [:]
        var changed = false
        for (path, url, modified, size) in try files() {
            if let old = seen[path], old.modified == modified, old.size == size {
                now[path] = old
                continue
            }
            let data = try Data(contentsOf: url)
            now[path] = Seen(modified: modified, size: size, version: Self.version(data))
            if now[path]?.version != seen[path]?.version {
                core.put(path, String(decoding: data, as: UTF8.self))
                changed = true
            }
        }
        for path in seen.keys where now[path] == nil {
            core.remove(path)
            changed = true
        }
        seen = now
        return changed
    }
    /// The same rule as the Mac: no dot names, no symlinks, Markdown only.
    private func files() throws -> [(String, URL, Date, Int)] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey, .fileSizeKey]
        var out: [(String, URL, Date, Int)] = []
        func walk(_ folder: URL, _ prefix: String) throws {
            for url in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys)) {
                // Foundation writes decomposed names. Everything else, the server included, uses composed ones.
                let name = url.lastPathComponent.precomposedStringWithCanonicalMapping
                if name.hasPrefix(".") { continue }
                let v = try url.resourceValues(forKeys: keys)
                if v.isSymbolicLink == true { continue }
                if v.isDirectory == true { try walk(url, prefix + name + "/") }
                else if v.isRegularFile == true, name.hasSuffix(".md") {
                    out.append((prefix + name, url, v.contentModificationDate ?? .distantPast, v.fileSize ?? 0))
                }
            }
        }
        try walk(root, "")
        return out
    }

    func rows(_ query: String, namesOnly: Bool = false) throws -> [Core.Row] { try core.find(query, namesOnly: namesOnly) }
    /// Each place that links here, grouped by note.
    func mentions(_ path: String) throws -> [(path: String, places: [Core.Mention])] {
        Dictionary(grouping: try core.mentions(path), by: \.path).map { ($0.key, $0.value) }
            .sorted { Self.title($0.path).localizedStandardCompare(Self.title($1.path)) == .orderedAscending }
    }
    /// The shortest link that still reaches the note.
    func link(to path: String, from origin: String) throws -> String {
        let name = Self.title(path)
        return try core.resolve(name, from: origin) == path ? name : String(path.dropLast(3))
    }
    func facts(_ path: String) throws -> Core.Facts? { try core.facts(path) }
    func resolve(_ target: String, from origin: String) throws -> String? { try core.resolve(target, from: origin) }
    func plan(_ input: SyncInput) throws -> SyncPlan { try core.plan(input) }
    func versions() throws -> [NoteVersion] {
        try refresh()
        return seen.map { NoteVersion(path: $0.key, version: $0.value.version) }
    }

    func read(_ path: String) throws -> String { String(decoding: try data(path), as: UTF8.self) }
    func data(_ path: String) throws -> Data { try Data(contentsOf: try url(path)) }

    /// Saves an edit. When the file moved on since the edit began, the version
    /// on disk is kept beside it.
    func save(_ path: String, _ text: String, expected: String) throws {
        let target = try url(path)
        if let disk = try? Data(contentsOf: target), disk != Data(expected.utf8), disk != Data(text.utf8) {
            try keep(disk, beside: path)
        }
        try put(Data(text.utf8), at: path)
        try refresh()
    }
    func create(_ name: String, text: String? = nil) throws -> String {
        var path = name.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
        if !path.hasSuffix(".md") { path += ".md" }
        let target = try url(path)
        if FileManager.default.fileExists(atPath: target.path) { throw Failure("“\(Self.title(path))” already exists.") }
        try put(Data((text ?? "# \(Self.title(path))\n\n").utf8), at: path)
        try refresh()
        return path
    }
    /// An empty note with the first free name, ready to be titled.
    func createUntitled(in folder: String) throws -> String {
        for n in 0... {
            let path = (folder.isEmpty ? "" : folder + "/") + (n == 0 ? "Untitled" : "Untitled \(n)") + ".md"
            let target = try url(path)
            if FileManager.default.fileExists(atPath: target.path) { continue }
            try put(Data(), at: path)
            try refresh()
            return path
        }
        fatalError()
    }
    /// Renames or moves a note and repairs the links to it, like the Mac does.
    /// Nothing is replaced. A failure puts every file back.
    func move(_ path: String, to wanted: String) throws -> String {
        let new = wanted.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
        if new == path { return path }
        try refresh()
        let source = try url(path), target = try url(new)
        let files = FileManager.default
        if files.fileExists(atPath: target.path) { throw Failure("“\(Self.title(new))” already exists.") }
        let plan = try core.move(path, to: new)
        guard plan.error.isEmpty else { throw Failure(plan.error) }
        try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try files.moveItem(at: source, to: target)
        do { try apply(plan.edits) } catch {
            try? files.moveItem(at: target, to: source)
            _ = try? refresh()
            throw error
        }
        try refresh()
        return new
    }
    /// All of the edits or none of them.
    private func apply(_ edits: [Core.Move.Edit]) throws {
        var done: [Core.Move.Edit] = []
        do {
            for edit in edits {
                guard try data(edit.path) == Data(edit.was.utf8) else { throw Failure("“\(Self.title(edit.path))” changed meanwhile. Try again.") }
                try put(Data(edit.body.utf8), at: edit.path)
                done.append(edit)
            }
        } catch {
            for edit in done { try? put(Data(edit.was.utf8), at: edit.path) }
            throw error
        }
    }
    /// Adds a note to the end of another. Links to it lead to the other one, and its file is set aside.
    func merge(_ path: String, into other: String) throws {
        try refresh()
        let plan = try core.merge(path, into: other)
        guard plan.error.isEmpty else { throw Failure(plan.error) }
        try apply(plan.edits)
        try delete(path)
    }
    func labels() throws -> [Core.Labels] { try core.labels() }
    func property(_ text: String, _ name: String, _ value: String, remove: Bool) throws -> String {
        let edit = try core.property(text, name, value, remove: remove)
        guard edit.ok else { throw Failure(edit.text) }
        return edit.text
    }
    func dates() -> [String: Date] { seen.mapValues(\.modified) }
    /// Every folder, the empty ones too. Only notes travel, so an empty folder stays on this iPhone.
    func folders() throws -> Set<String> {
        var out: Set<String> = []
        func walk(_ folder: URL, _ prefix: String) throws {
            for url in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: .skipsHiddenFiles) {
                let v = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard v.isDirectory == true, v.isSymbolicLink != true else { continue }
                let path = prefix + url.lastPathComponent.precomposedStringWithCanonicalMapping
                out.insert(path)
                try walk(url, path + "/")
            }
        }
        try walk(root, "")
        return out
    }
    func createFolder(_ path: String) throws {
        let folder = try url(path + "/note.md").deletingLastPathComponent() // the same rules as for a note's folder
        if FileManager.default.fileExists(atPath: folder.path) { throw Failure("“\(path)” already exists.") }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    /// Only while nothing is in it.
    func removeFolder(_ path: String) throws {
        let folder = try url(path + "/note.md").deletingLastPathComponent()
        guard try FileManager.default.contentsOfDirectory(atPath: folder.path).allSatisfy({ $0 == ".DS_Store" }) else { throw Failure("“\(path)” is not empty.") }
        try FileManager.default.removeItem(at: folder)
    }
    func delete(_ path: String) throws {
        let data = try data(path)
        try setAside(path, data)
        try refresh()
    }

    // Sync steps. Each one acts only if the note still has the version the plan saw.
    func holds(_ path: String, _ version: String) -> Bool {
        ((try? data(path)).map(Self.version) ?? "") == version
    }
    func settle(_ path: String, _ data: Data, over version: String) throws -> Bool {
        guard holds(path, version) else { return false }
        try put(data, at: path)
        return true
    }
    func erase(_ path: String, _ version: String) throws -> Bool {
        guard let data = try? data(path), Self.version(data) == version else { return false }
        try setAside(path, data)
        return true
    }

    private func setAside(_ path: String, _ data: Data) throws {
        let keep = removed.appending(path: "\(path.dropLast(3)) \(Self.version(data).prefix(8)).md")
        try FileManager.default.createDirectory(at: keep.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: keep, options: .atomic)
        try FileManager.default.removeItem(at: try url(path))
    }
    /// An earlier copy may have been edited since. It is never replaced.
    private func keep(_ data: Data, beside path: String) throws {
        let name = Self.copyName(path, who: "other device", version: Self.version(data))
        for n in 1... {
            let free = n == 1 ? name : "\(name.dropLast(3)) \(n).md"
            guard let there = try? self.data(free) else {
                if FileManager.default.fileExists(atPath: try url(free).path) { continue }
                return try put(data, at: free)
            }
            if there == data { return }
        }
    }
    private func put(_ data: Data, at path: String) throws {
        let target = try url(path)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: target, options: .atomic)
    }
    /// Refuses anything that would leave the vault, including through a symlink.
    private func url(_ path: String) throws -> URL {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        let fine = path.hasSuffix(".md") && parts.allSatisfy { part in
            !part.isEmpty && !part.hasPrefix(".") && part.utf8.count <= 255 && !part.contains { $0.isNewline || $0 == "\0" || $0 == "\\" }
        }
        guard fine else { throw Failure("Use a name without a leading dot or a backslash.") }
        var here = root
        for part in parts {
            here.append(path: String(part))
            if (try? here.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true {
                throw Failure("This folder points outside the vault.")
            }
        }
        return here
    }

    static func title(_ path: String) -> String { String(path.split(separator: "/").last?.dropLast(3) ?? "") }
    static func folder(_ path: String) -> String { path.split(separator: "/").dropLast().joined(separator: "/") }
    static func copyName(_ path: String, who: String, version: String) -> String {
        "\(path.dropLast(3)) (conflict \(who) \(version.prefix(8))).md"
    }
}
