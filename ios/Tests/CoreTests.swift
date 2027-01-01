import Foundation
import Testing
@testable import Hematite

/// Prepared by tests/ios.py: a vault, and what the Mac binary answered about it.
private let lab: URL? = ProcessInfo.processInfo.environment["HEMATITE_LAB"].map { URL(fileURLWithPath: $0) }

private struct Expected: Decodable {
    struct Relations: Decodable { let outgoing, backlinks, missing: [String] }
    let search: [String: [String]]
    let quick: [String: [String]]
    let links: [String: Relations]
    let follow: [[String]]
}
private func temporary() throws -> URL {
    let url = URL.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}
private func median(_ runs: Int, _ work: () throws -> Void) rethrows -> Double {
    var all: [Double] = []
    for _ in 0..<runs {
        let t = ContinuousClock.now
        try work()
        all.append((ContinuousClock.now - t) / .milliseconds(1))
    }
    return all.sorted()[runs / 2]
}

@Suite(.serialized, .enabled(if: lab != nil)) struct Shared {
    /// The iPhone and the Mac answer the same, and what each answer costs.
    @Test func matchesTheMac() async throws {
        let lab = try #require(lab)
        let expected = try JSONDecoder().decode(Expected.self, from: Data(contentsOf: lab.appending(path: "expected.json")))
        let vault = lab.appending(path: "Vault")
        let notebook = try Notebook(root: vault, removed: temporary())
        var clock = ContinuousClock.now
        try await notebook.refresh()
        let cold = (ContinuousClock.now - clock) / .milliseconds(1)
        clock = .now
        #expect(try await !notebook.refresh())
        let warm = (ContinuousClock.now - clock) / .milliseconds(1)

        let versions = try await notebook.versions()
        let core = Core()
        var texts: [(String, String)] = []
        for v in versions { texts.append((v.path, try await notebook.read(v.path))) }
        clock = .now
        for (path, text) in texts { core.put(path, text) }
        let index = (ContinuousClock.now - clock) / .milliseconds(1)

        for (query, paths) in expected.search { #expect(try core.find(query).map(\.path) == paths, "search \(query)") }
        for (query, paths) in expected.quick { #expect(try core.find(query, namesOnly: true).map(\.path) == paths, "quick \(query)") }
        for (path, r) in expected.links {
            let mine = try #require(try core.facts(path)).relations
            #expect(mine.outgoing == r.outgoing && mine.backlinks == r.backlinks && mine.missing == r.missing, "links \(path)")
        }
        for row in expected.follow { #expect(try core.resolve(row[1], from: row[0]) ?? "" == row[2], "\(row)") }

        // The same search written the obvious way in Swift, with the same result.
        func plain(_ q: String) -> [String] {
            let q = q.lowercased()
            return texts.filter { $0.0.lowercased().contains(q) || $0.1.lowercased().contains(q) }.map(\.0).sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
        }
        #expect(plain("hydrophone") == expected.search["hydrophone"])
        let input = SyncInput(base: versions, local: versions, remote: versions, device: "iPhone")
        #expect(try core.plan(input).steps.isEmpty)
        let result: [String: Double] = [
            "notes": Double(texts.count),
            "kilobytes": Double(texts.reduce(0) { $0 + $1.1.utf8.count }) / 1024,
            "open_folder_ms": cold, "recheck_folder_ms": warm, "blood_index_ms": index,
            "blood_search_rare_ms": try median(21) { _ = try core.find("hydrophone") },
            "swift_search_rare_ms": median(21) { _ = plain("hydrophone") },
            "blood_search_all_ms": try median(21) { _ = try core.find("water") },
            "swift_search_all_ms": median(21) { _ = plain("water") },
            "blood_facts_ms": try median(21) { _ = try core.facts("Expeditions/Black Lake.md") },
            "blood_plan_ms": try median(21) { _ = try core.plan(input) },
            "blood_call_ms": try median(101) { _ = try core.resolve("", from: "") },
        ]
        try JSONEncoder().encode(result).write(to: lab.appending(path: "measured.json"))
    }

    /// Two phones on the real Worker. Mirrors tests/sync.py.
    @Test func keepsBothSidesOfACollision() async throws {
        let env = ProcessInfo.processInfo.environment
        let config = try SyncConfig(endpoint: try #require(env["HEMATITE_LAB_URL"]), vault: "phones")
        func device(_ name: String) throws -> (Notebook, SyncClient) {
            var config = config
            config.device = name
            let home = try temporary()
            let notebook = try Notebook(root: home.appending(path: "Notes"), removed: home.appending(path: "Removed"))
            return (notebook, SyncClient(config: config, token: env["HEMATITE_LAB_TOKEN"]!, notebook: notebook, state: home.appending(path: "state.json")))
        }
        func same(_ a: Notebook, _ b: Notebook) async throws -> Bool { try await Set(a.versions()) == Set(b.versions()) }
        let (a, syncA) = try device("A"), (b, syncB) = try device("B")
        let note = try await a.create("Trips/Ålesund 50% #1")
        let first = await syncA.sync()
        try #require(first.pushed == [note], "\(first)")
        #expect(await syncB.sync().pulled == [note])
        #expect(await syncB.sync().message == "Up to date")

        let text = try await a.read(note)
        try await a.save(note, "From A", expected: text)
        try await b.save(note, "From B", expected: text)
        // Both at once. The server lets one win, the other keeps a copy.
        async let one = syncA.sync(), two = syncB.sync()
        let copies = await one.conflicts + two.conflicts
        try #require(copies.count == 1)
        _ = await syncA.sync(); _ = await syncB.sync()
        #expect(try await same(a, b))
        #expect(try await Set([a.read(note), a.read(copies[0])]) == ["From A", "From B"])

        // A local edit made after the plan, while the download is under way
        try await b.save(copies[0], "Newer on disk", expected: b.read(copies[0]))
        #expect(try await !b.settle(copies[0], Data("Late".utf8), over: Notebook.version(Data("stale".utf8))))
        #expect(try await b.read(copies[0]) == "Newer on disk")
        _ = await syncB.sync()
        try await a.delete(copies[0])
        #expect(await syncA.sync().pulled == [copies[0]]) // the edit beats the deletion
        try await a.delete(copies[0])
        #expect(await syncA.sync().retired == [copies[0]])
        #expect(await syncB.sync().erased == [copies[0]])
        #expect(try await same(a, b))

        let (_, wrong) = try device("C")
        _ = wrong
        let bad = SyncClient(config: config, token: String(repeating: "x", count: 64), notebook: a, state: try temporary().appending(path: "s"))
        #expect(await bad.sync().state == .setup)
    }
}

@Suite struct Files {
    /// A rename keeps every link working, and never lands on another note.
    @Test func renamingRepairsLinksAndReplacesNothing() async throws {
        let n = try Notebook(root: temporary(), removed: temporary())
        let old = try await n.create("Lake"), other = try await n.create("Trips/Log")
        let text = "See [[Lake]], [[lake#Shore|the shore]] and [[Elsewhere]].\n```\n[[Lake]]\n```\n"
        try await n.save(other, text, expected: n.read(other))
        #expect(try await n.mentions(old).map(\.places.count) == [2])

        let new = try await n.move(old, to: "Water/Black Lake.md")
        #expect(try await n.read(other) == "See [[Water/Black Lake]], [[Water/Black Lake#Shore|the shore]] and [[Elsewhere]].\n```\n[[Lake]]\n```\n")
        #expect(try await n.resolve("Black Lake", from: other) == new)
        #expect(try await n.link(to: new, from: other) == "Black Lake")
        #expect(try await Set(n.versions().map(\.path)) == [new, other])

        let before = try await n.versions()
        for bad in [other, "../Out.md", "a|b.md", ".hidden.md", "Water/.md"] {
            await #expect(throws: (any Error).self, "\(bad)") { _ = try await n.move(new, to: bad) }
        }
        #expect(try await Set(n.versions()) == Set(before))
    }
    /// Both texts end up in one note, and every link to the old one leads there.
    @Test func mergingMovesTextAndLinks() async throws {
        let n = try Notebook(root: temporary(), removed: temporary())
        let old = try await n.create("Lake", text: "# Lake\n\nCold. See [[Log]].\n"), into = try await n.create("Trips/Log", text: "---\ntags: [a]\n---\nFirst.\n")
        let other = try await n.create("Index", text: "[[Lake#Shore|shore]] and [[Log]]\n")
        try await n.merge(old, into: into)
        let merged = try await n.read(into)
        #expect(merged.hasPrefix("---\ntags: [a]\n---\nFirst.\n") && merged.contains("# Lake\n\nCold."))
        #expect(try await n.read(other) == "[[Trips/Log#Shore|shore]] and [[Log]]\n")
        #expect(try await Set(n.versions().map(\.path)) == [into, other])
        await #expect(throws: (any Error).self) { try await n.merge(into, into: into) }
        #expect(try await n.read(into) == merged)
    }
    /// The sync changed the file while it was open in the editor.
    @Test func savingOverANewerFileKeepsIt() async throws {
        let n = try Notebook(root: temporary(), removed: temporary())
        let path = try await n.create("Draft")
        let before = try await n.read(path)
        #expect(try await n.settle(path, Data("Arrived".utf8), over: Notebook.version(Data(before.utf8))))
        try await n.save(path, "Typed", expected: before)
        let all = try await n.versions().map(\.path).sorted()
        #expect(all.count == 2 && all[0].contains("conflict other device"))
        #expect(try await n.read(path) == "Typed")
        #expect(try await n.read(all[0]) == "Arrived")
        // The copy was edited, then the same version arrives once more.
        try await n.save(all[0], "Edited copy", expected: "Arrived")
        #expect(try await n.settle(path, Data("Arrived".utf8), over: Notebook.version(Data("Typed".utf8))))
        try await n.save(path, "Typed again", expected: "Typed")
        #expect(try await n.read(all[0]) == "Edited copy")
        #expect(try await n.versions().count == 3)
    }
    @Test func nothingLeavesTheVault() async throws {
        let home = try temporary()
        let n = try Notebook(root: home.appending(path: "Vault"), removed: temporary())
        try FileManager.default.createSymbolicLink(at: home.appending(path: "Vault/Link"), withDestinationURL: home)
        for path in ["../Out.md", "/Out.md", "a/../../Out.md", ".hidden.md", "a//b.md", "Link/Out.md", "a\\b.md", "Out.txt"] {
            await #expect(throws: (any Error).self, "\(path)") { _ = try await n.settle(path, Data("x".utf8), over: "") }
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: home.path) == ["Vault"])
    }
    @Test func setupRefusesPlainHttpAndOddHosts() throws {
        for bad in ["http://example.com", "https://a:b@example.com", "https://example.com?x=1", "ftp://x", "http://127.0.0.1.example.com", ""] {
            #expect(throws: (any Error).self, "\(bad)") { try SyncConfig(endpoint: bad, vault: "field") }
        }
        #expect(throws: (any Error).self) { try SyncConfig(endpoint: "https://example.com", vault: "../x") }
        #expect(try SyncConfig(endpoint: "https://example.com/", vault: "field").endpoint.absoluteString == "https://example.com")
    }
    @Test func aTaskTapChangesOneCharacter() throws {
        let source = "---\ntags: a\n---\n# T\r\n\n  - [ ] One [[Link|x]]\n- [x] Two\n"
        let blocks = MarkdownBlock.parse(source)
        #expect(blocks.map(\.kind) == [.heading(1), .task(1, false), .task(0, true)])
        #expect(MarkdownBlock.toggleTask(in: source, line: blocks[1].id) == source.replacing("- [ ] One", with: "- [x] One"))
        #expect(String(MarkdownBlock.inline("See [[A b#C|there]] `[[no]]` ==hi==").characters) == "See there [[no]] hi")
    }
}

/// Typing survives everything that can take a note off the screen.
@MainActor @Suite(.serialized) struct Tabs {
    @Test func aDraftIsSavedBeforeAnotherNoteOpens() async throws {
        let model = AppModel()
        await model.reload()
        let space = model.workspace, name = "Draft " + UUID().uuidString.prefix(6)
        await model.create(name)
        let document = try #require(space.document), path = document.path
        await document.load()
        document.begin(.body)
        document.draft += "Typed"
        await space.open("Reference/Hydrophone.md")
        #expect(space.document?.path == "Reference/Hydrophone.md")
        #expect(try await model.notebook.read(path).hasSuffix("Typed"))

        // A rename while typing takes the unsaved text and the history along.
        await space.back()
        let again = try #require(space.document)
        await again.load()
        again.begin(.body)
        again.draft += " more"
        #expect(await model.move(path, to: "Renamed \(name).md"))
        again.draft += " and more"
        #expect(await again.finish())
        #expect(try await model.notebook.read("Renamed \(name).md").hasSuffix("Typed more and more"))
        #expect(!model.rows.contains { $0.path == path })
        #expect(space.tab.path == "Renamed \(name).md")

        // A save that cannot work keeps the note and its text on screen.
        let folder = model.notebook.root
        again.begin(.body)
        again.draft += " unsaved"
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        await space.open("Reference/Hydrophone.md")
        #expect(space.document === again && again.editing && again.draft.hasSuffix("unsaved"))
        #expect(model.problem != nil)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        await model.delete(again.path)
        #expect(space.document == nil && !FileManager.default.fileExists(atPath: folder.appending(path: "Renamed \(name).md").path))
    }
    /// The editor shows the text without its properties. Neither side may eat the other.
    @Test func propertiesAndTextKeepEachOther() async throws {
        let model = AppModel()
        await model.reload()
        let name = "Props " + UUID().uuidString.prefix(6), front = "---\n# mine\ntags: [a]\n---\n"
        let path = try await model.notebook.create(String(name), text: front + "Body\r\n\n---\nEnd")
        await model.workspace.open(path)
        let document = try #require(model.workspace.document)
        document.begin(.body)
        #expect(document.text == "Body\r\n\n---\nEnd")
        document.text += " typed"
        await document.set(.init(name: "rating", values: ["4"], kind: .number))
        #expect(document.text == "Body\r\n\n---\nEnd typed")
        #expect(await document.finish())
        #expect(try await model.notebook.read(path) == "---\n# mine\ntags: [a]\nrating: 4\n---\nBody\r\n\n---\nEnd typed")
        await document.set(.init(name: "rating", values: [], kind: .number), remove: true)
        #expect(try await model.notebook.read(path) == front + "Body\r\n\n---\nEnd typed")
        await model.delete(path)
    }
    /// A new name or type stays on the lines of its property. Nothing else in the file moves.
    @Test func propertiesKeepTheirNeighbours() async throws {
        let text = "---\r\n# mine\r\nwith: \"[[Salt marsh]]\" # who\r\nlist:\r\n  - 'it''s'\r\n  - \"Doe, Jane\"\r\n\r\nflow: [\"[[A]]\", 'b, c', d]\r\n---\r\nwith: body"
        #expect(NoteProperty.parse(text).map(\.values) == [["[[Salt marsh]]"], ["it's", "Doe, Jane"], ["[[A]]", "b, c", "d"]])
        #expect(NoteProperty.renaming("list", like: "---\nnames: x\n---\n", in: text) == text.replacing("list:", with: "names:"))
        #expect(NoteProperty.replacing("with", with: "---\nwith:\n  - one\n  - two\n---\n", in: text) == text.replacing("with: \"[[Salt marsh]]\" # who\r\n", with: "with:\r\n  - one\r\n  - two\r\n"))
        #expect(NoteProperty.replacing("LIST", with: "---\nlist: x\n---\n", in: text)?.contains("list: x\r\n\r\nflow") == true)
        #expect(NoteProperty.replacing("gone", with: "---\ngone: x\n---\n", in: text) == nil)
    }
    /// What is typed into the card lands in the file, and an open [[ becomes a link there.
    @Test func propertiesAreTypedInPlace() async throws {
        let model = AppModel()
        await model.reload()
        let home = model.name, vault = "Properties " + UUID().uuidString
        await model.create(vault: vault)
        try #require(model.name == vault)
        // The editor infers the type from another note in the same vault.
        _ = try await model.notebook.create("Example", text: "---\nplaces: [Lake, Bay]\n---\n")
        let path = try await model.notebook.create("Typed", text: "Body")
        await model.workspace.open(path)
        let document = try #require(model.workspace.document), fields = document.fields!, page = EditorView(live: true), input = InlineInput()
        document.editor = page
        input.fields = fields
        func type(_ text: String, at spot: PropertyFields.Spot) {
            fields.began(spot, in: input)
            input.put(text, caret: text.utf16.count)
        }
        func file() async throws -> String { await fields.settle(); return try await model.notebook.read(path) }

        fields.begin(.name(nil))
        #expect(document.editing && fields.adding)
        type("places", at: .name(nil))
        fields.enter()
        #expect(try await file() == "---\nplaces: []\n---\nBody")
        type("see [[hyd", at: .value("places", nil))
        #expect(fields.field?.link == "hyd")
        input.put("[[hyd", caret: 5)
        fields.choose(link: "Hydrophone")
        #expect(input.text.isEmpty)
        input.put("North, far")
        fields.enter()
        type("[[Black Lake", at: .value("places", nil))
        fields.ended(.value("places", nil))
        #expect(try await file() == "---\nplaces: [\"[[Hydrophone]]\", \"North, far\", \"[[Black Lake]]\"]\n---\nBody")
        fields.began(.value("places", nil), in: input)
        fields.back()
        type("South", at: .value("places", 1))
        fields.ended(.value("places", 1))
        #expect(try await file() == "---\nplaces: [\"[[Hydrophone]]\", South]\n---\nBody")
        fields.turn(try #require(fields.property("places")), into: .text)
        #expect(try await file() == "---\nplaces: \"[[Hydrophone]], South\"\n---\nBody")
        type("Area", at: .name("places"))
        fields.ended(.name("places"))
        type("[[Salt marsh", at: .value("Area", nil))
        fields.ended(.value("Area", nil))
        #expect(try await file() == "---\nArea: \"[[Salt marsh]]\"\n---\nBody")
        fields.turn(try #require(fields.property("Area")), into: .list) // quoted text becomes a real list
        #expect(NoteProperty.parse(try await file()) == [.init(name: "Area", values: ["[[Salt marsh]]"], kind: .list)])
        fields.remove("Area")
        #expect(try await file() == "Body")
        // “Add tag” without a tag leaves nothing behind.
        fields.begin(adding: "tags")
        #expect(try await file() == "---\ntags: []\n---\nBody")
        type("", at: .value("tags", nil))
        fields.ended(.value("tags", nil))
        #expect(try await file() == "Body")
        #expect(await document.finish())
        await model.open(vault: home)
        await model.remove(vault: vault)
    }
    /// Every command has its own name, so a pin or the slash menu never runs another one.
    @Test func commandsAreOneListWithoutDoubles() async throws {
        let model = AppModel()
        await model.reload()
        await model.workspace.open("Expeditions/Black Lake.md")
        let all = model.commands(Stage())
        #expect(Set(all.map(\.id)).count == all.count && Set(all.map(\.title)).count == all.count)
        #expect(model.slashCommands(Stage()).first?.title == "Template: Session")
        #expect(Command.match(all, "  HEAD 2 ").map(\.id) == ["heading.2"])
        #expect(Command.match(all, "bold").first?.id == "format.bold")
    }
    /// Another vault keeps its own notes and tabs, and deleting one never takes the open one.
    @Test func vaultsStayApart() async throws {
        let model = AppModel()
        await model.reload()
        let home = model.name, rows = model.rows.count, name = "Vault " + UUID().uuidString.prefix(6)
        await model.create(vault: String(name))
        #expect(model.name == name && model.rows.isEmpty && model.config == nil)
        await model.create("Only here")
        await model.remove(vault: model.name)
        #expect(model.vaults.contains(String(name)))
        await model.create(vault: "../Out")
        #expect(model.name == name && model.problem != nil)
        model.problem = nil
        await model.open(vault: home)
        #expect(model.rows.count == rows && !model.rows.contains { $0.path == "Only here.md" })
        await model.remove(vault: String(name))
        #expect(!model.vaults.contains(String(name)))
    }
}
