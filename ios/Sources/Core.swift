import Foundation
import HematiteCore

/// The Mac engine's note index, compiled from the same Blood source.
/// Blood owns the memory behind `shelf`. Every call is exclusive.
final class Core {
    struct Row: Decodable, Identifiable, Hashable {
        let path: String
        let preview: String
        var id: String { path }
    }
    struct Facts: Decodable, Equatable {
        struct Relations: Decodable, Equatable {
            let outgoing: [String]
            let backlinks: [String]
            let missing: [String]
        }
        let relations: Relations
        let headings: [String]
        let tags: [String]
        let words: Int
    }
    /// One link to a note, with the line it stands in.
    struct Mention: Decodable, Hashable {
        let path, before, link, after: String
    }
    struct Move: Decodable {
        struct Edit: Decodable { let path, was, body: String }
        let error: String
        let edits: [Edit]
    }
    struct Trap: Error, CustomStringConvertible {
        let description: String
    }

    private let shelf: UInt64

    init() {
        hematite_rt_thread_enter()
        shelf = hematite_open()
        precondition(shelf != 0, "The Blood core did not start.")
    }
    deinit { _ = hematite_close(shelf) }

    func put(_ path: String, _ text: String) {
        hematite_rt_thread_enter()
        bytes(path) { p, pn in bytes(text) { t, tn in _ = hematite_put(shelf, p, pn, t, tn) } }
    }
    func remove(_ path: String) {
        hematite_rt_thread_enter()
        bytes(path) { _ = hematite_remove(shelf, $0, $1) }
    }
    func find(_ query: String, namesOnly: Bool = false) throws -> [Row] {
        try decode(bytes(query) { hematite_find(shelf, $0, $1, namesOnly) })
    }
    func facts(_ path: String) throws -> Facts? {
        try decode(bytes(path) { hematite_facts(shelf, $0, $1) })
    }
    func mentions(_ path: String) throws -> [Mention] {
        try decode(bytes(path) { hematite_mentions(shelf, $0, $1) })
    }
    /// What other notes must say after a move. Nothing is written here.
    func move(_ path: String, to new: String) throws -> Move {
        try decode(bytes(path) { p, pn in bytes(new) { n, nn in hematite_move(shelf, p, pn, n, nn) } })
    }
    func merge(_ path: String, into other: String) throws -> Move {
        try decode(bytes(path) { p, pn in bytes(other) { o, on in hematite_merge(shelf, p, pn, o, on) } })
    }
    /// Tags and properties of every note that has any.
    struct Labels: Decodable, Hashable {
        struct Value: Decodable, Hashable { let name: String, list: Bool, values: [String] }
        let path: String
        let tags: [String]
        let properties: [Value]
    }
    func labels() throws -> [Labels] {
        hematite_rt_thread_enter()
        return try decode(hematite_labels(shelf))
    }
    func property(_ text: String, _ name: String, _ value: String, remove: Bool) throws -> (ok: Bool, text: String) {
        struct Edit: Decodable { let ok: Bool, text: String }
        let edit: Edit = try decode(bytes(text) { t, tn in bytes(name) { n, nn in bytes(value) { v, vn in hematite_property(shelf, t, tn, n, nn, v, vn, remove) } } })
        return (edit.ok, edit.text)
    }
    func resolve(_ target: String, from origin: String) throws -> String? {
        let found = try reply(bytes(origin) { o, on in bytes(target) { t, tn in hematite_resolve(shelf, o, on, t, tn) } })
        return found.isEmpty ? nil : String(decoding: found, as: UTF8.self)
    }
    func plan(_ input: SyncInput) throws -> SyncPlan {
        let listings = try JSONEncoder().encode(input)
        return try decode(listings.withUnsafeBytes {
            let raw = $0.bindMemory(to: UInt8.self)
            hematite_rt_thread_enter()
            return hematite_plan(shelf, raw.baseAddress, raw.count)
        })
    }

    private func bytes<R>(_ text: String, _ body: (UnsafePointer<UInt8>?, Int) -> R) -> R {
        hematite_rt_thread_enter()
        var text = text
        return text.withUTF8 { body($0.baseAddress, $0.count) }
    }
    /// A Blood trap returns zero and leaves a record on this thread.
    private func reply(_ length: UInt64) throws -> Data {
        if hematite_rt_last_trap_code() != 0 {
            throw Trap(description: String(cString: hematite_rt_last_trap_msg()))
        }
        guard length != .max else { throw Trap(description: "The Blood core refused the call.") }
        guard length > 0 else { return Data() }
        var out = Data(count: Int(length))
        let taken = out.withUnsafeMutableBytes { raw in
            let buffer = raw.bindMemory(to: UInt8.self)
            return hematite_take(shelf, buffer.baseAddress, buffer.count)
        }
        guard taken else { throw Trap(description: "The Blood core lost a reply.") }
        return out
    }
    private func decode<T: Decodable>(_ length: UInt64) throws -> T {
        try JSONDecoder().decode(T.self, from: reply(length))
    }
}

struct NoteVersion: Codable, Hashable {
    var path: String
    var version: String
    var deleted = false

    init(path: String, version: String) {
        self.path = path
        self.version = version
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        path = try c.decode(String.self, forKey: .path)
        version = try c.decode(String.self, forKey: .version)
        deleted = try c.decodeIfPresent(Bool.self, forKey: .deleted) ?? false
    }
}
struct SyncInput: Encodable {
    var base: [NoteVersion]
    var local: [NoteVersion]
    var remote: [NoteVersion]
    var device: String
}
struct SyncStep: Decodable {
    enum Op: String, Decodable { case pull, push, conflict, erase, retire, blocked }
    let op: Op
    let path, expect, remote, local, copy, message: String
}
struct SyncPlan: Decodable {
    let steps: [SyncStep]
    let base: [NoteVersion]
    let risky: Bool
}
