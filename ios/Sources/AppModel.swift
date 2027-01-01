import Observation
import SwiftUI

@MainActor @Observable
final class AppModel {
    private(set) var notebook: Notebook
    private(set) var rows: [Core.Row] = []
    private(set) var loaded = false
    /// Bumped whenever a file changed, so an open note knows to look again.
    private(set) var revision = 0
    /// Every folder, with or without notes in it.
    private(set) var folders: Set<String> = []
    private(set) var dates: [String: Date] = [:]
    private(set) var vaults: [String] = []
    var prefs = Prefs.load() {
        didSet {
            Palette.now = .named(prefs.theme)
            if prefs != oldValue { prefs.save() }
        }
    }
    /// The one vault that syncs. Another vault can be open meanwhile.
    private(set) var link: SyncConfig?
    var config: SyncConfig? { link.flatMap { ($0.folder ?? $0.vault) == name ? $0 : nil } }
    private(set) var report = SyncReport()
    private(set) var syncing = false
    private(set) var workspace: Workspace
    var problem: String?

    private var client: SyncClient?
    private var soon: Task<Void, Never>?
    private let documents = URL.documentsDirectory
    private let support = URL.applicationSupportDirectory

    var name: String { notebook.root.lastPathComponent }

    init() {
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        let config = (try? Data(contentsOf: support.appending(path: "sync.json"))).flatMap { try? JSONDecoder().decode(SyncConfig.self, from: $0) }
        let folder = UserDefaults.standard.string(forKey: "folder") ?? config.map { $0.folder ?? $0.vault } ?? Self.sample
        if folder == Self.sample { Self.seed(documents.appending(path: Self.sample)) }
        do { notebook = try Notebook(root: documents.appending(path: folder), removed: support.appending(path: "Removed")) }
        catch { fatalError("Cannot open \(folder): \(error)") }
        workspace = Workspace(folder)
        workspace.model = self
        link = config
        Palette.now = .named(prefs.theme)
        if let data = try? Data(contentsOf: support.appending(path: "sync-status.json")), let last = try? JSONDecoder().decode(SyncReport.self, from: data) { report = last }
        connect()
    }
    static let sample = "Sample notes"
    private static func seed(_ folder: URL) {
        guard !FileManager.default.fileExists(atPath: folder.path), let bundled = Bundle.main.url(forResource: "Fieldwork", withExtension: nil) else { return }
        try? FileManager.default.copyItem(at: bundled, to: folder)
    }
    private func connect() {
        guard let config else { client = nil; return }
        do {
            let access = try SyncAccess.load(for: config)
            client = SyncClient(config: config, token: access.token, notebook: notebook,
                                state: support.appending(path: "sync-state.json"), cipher: try access.cipher(for: config))
        } catch {
            client = nil
            report = SyncReport(state: .setup, message: error.localizedDescription)
        }
    }

    // Notes

    func reload() async {
        await attempt { try await self.notebook.refresh() }
        await list()
        loaded = true
        workspace.start(notes: rows)
    }
    private func list() async {
        let notebook = notebook
        guard let found = try? await notebook.rows(""), notebook === self.notebook else { return }
        dates = await notebook.dates()
        if found != rows { rows = found }
        if let all = try? await notebook.folders(), all != folders { folders = all }
        findVaults()
    }
    /// Writes what is on screen, before something reads the files.
    func flush() async { await workspace.document?.fields.flush(); _ = await workspace.document?.save(quiet: true) }
    /// Every change to a file ends here.
    func changed() async {
        revision += 1
        await list()
        syncSoon()
    }
    /// A name from a link or the quick switcher. Opens it for typing.
    func create(_ name: String) async {
        guard await workspace.leave() else { return }
        await attempt {
            let path = try await self.notebook.create(name)
            await self.changed()
            await self.workspace.open(path, edit: .body)
        }
    }
    func createUntitled(in wanted: String? = nil) async {
        guard await workspace.leave() else { return }
        let folder = wanted ?? (prefs.newNotesBesideCurrent ? workspace.document.map { Notebook.folder($0.path) } ?? "" : "")
        await attempt {
            let path = try await self.notebook.createUntitled(in: folder)
            await self.changed()
            await self.workspace.open(path, edit: .title)
        }
    }
    /// The open note moves through its document, so no autosave lands on the old name.
    @discardableResult
    func move(_ path: String, to new: String) async -> Bool {
        let document = workspace.document
        guard await document?.save() ?? true else { return false }
        do {
            let now = if let document, document.path == path { try await document.move(to: new) } else { try await notebook.move(path, to: new) }
            workspace.moved(path, to: now)
            await changed()
            return true
        } catch {
            problem = error.localizedDescription
            return false
        }
    }
    func merge(_ path: String, into other: String) async {
        guard await workspace.leave() else { return }
        await attempt {
            try await self.notebook.merge(path, into: other)
            self.workspace.moved(path, to: other)
            await self.changed()
            await self.workspace.open(other)
        }
    }
    func createFolder(_ name: String, in parent: String) async {
        let path = (parent.isEmpty ? "" : parent + "/") + name.trimmingCharacters(in: .whitespaces)
        await attempt {
            try await self.notebook.createFolder(path)
            self.workspace.folders.insert(path)
        }
        await list()
    }
    func removeFolder(_ path: String) async {
        await attempt { try await self.notebook.removeFolder(path) }
        await list()
    }

    // Daily and weekly notes

    /// A note with this name, wherever it lives.
    func note(named name: String) -> String? { rows.first { Notebook.title($0.path) == name }?.path }
    func openDay(_ date: Date) async { await openDated(Days.day(date), template: prefs.dailyTemplate) }
    func openWeek(_ date: Date) async { await openDated(Days.week(date), template: "") }
    private func openDated(_ name: String, template: String) async {
        guard await workspace.leave() else { return }
        if let path = note(named: name) { return await workspace.open(path) }
        await attempt {
            let text = template.isEmpty ? nil : Template.render(try await self.notebook.read(template), title: name)
            let path = try await self.notebook.create((self.prefs.dailyFolder.isEmpty ? "" : self.prefs.dailyFolder + "/") + name, text: text)
            await self.changed()
            await self.workspace.open(path, edit: .end)
        }
    }

    // Vaults

    private func findVaults() {
        let found = (try? FileManager.default.contentsOfDirectory(at: documents, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? []
        let names = found.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }.map(\.lastPathComponent).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        if names != vaults { vaults = names }
    }
    func open(vault name: String) async {
        guard name != self.name, await workspace.leave() else { return }
        soon?.cancel()
        await attempt {
            let notebook = try Notebook(root: self.documents.appending(path: name), removed: self.support.appending(path: "Removed"))
            self.client = nil
            await self.show(notebook)
            self.connect()
        }
        await sync()
    }
    func create(vault name: String) async {
        let name = name.trimmingCharacters(in: .whitespaces)
        await attempt {
            guard !name.isEmpty, name.count <= 80, !name.hasPrefix("."), !name.contains("/"), !name.contains(":"), !name.contains("\\") else { throw Notebook.Failure("Use a name without a leading dot, a slash or a colon.") }
            guard !self.vaults.contains(where: { $0.lowercased() == name.lowercased() }) else { throw Notebook.Failure("“\(name)” already exists.") }
            try FileManager.default.createDirectory(at: self.documents.appending(path: name), withIntermediateDirectories: false)
            await self.open(vault: name)
        }
    }
    /// Sets the folder aside, like a deleted note. Never the open one or the one that syncs.
    func remove(vault name: String) async {
        guard name != self.name, name != link.map({ $0.folder ?? $0.vault }) else { return }
        await attempt {
            let keep = self.support.appending(path: "Removed/Vaults")
            try FileManager.default.createDirectory(at: keep, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: self.documents.appending(path: name), to: keep.appending(path: "\(name) \(Int(Date.now.timeIntervalSince1970))"))
        }
        findVaults()
    }

    func delete(_ path: String) async {
        if workspace.document?.path == path { guard await workspace.leave() else { return } }
        await attempt {
            try await self.notebook.delete(path)
            self.workspace.removed(path)
        }
        await changed()
    }
    func attempt(_ work: () async throws -> Void) async {
        do { try await work() } catch { problem = error.localizedDescription }
    }

    // Sync

    /// R2 takes one write per second for a note, and typing comes in bursts.
    private func syncSoon() {
        guard client != nil else { return }
        soon?.cancel()
        soon = Task {
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { await sync() }
        }
    }
    func sync(allowDeletes: Bool = false, quiet: Bool = false) async {
        guard let client else { return }
        if !quiet { syncing = true }
        defer { syncing = false }
        await flush()
        let r = await client.sync(allowDeletes: allowDeletes)
        guard client === self.client else { return }
        let touched = r.pulled + r.erased + r.conflicts
        // A quiet check that found nothing keeps the last interesting result on screen.
        let moved = !(touched + r.pushed + r.retired).isEmpty
        if moved || !quiet || r.state != report.state { report = r } else { report.at = r.at }
        try? JSONEncoder().encode(report).write(to: support.appending(path: "sync-status.json"), options: .atomic)
        if !touched.isEmpty {
            await attempt { try await self.notebook.refresh() }
            revision += 1
            await list()
        }
    }
    /// Runs while the app is in front.
    func stayCurrent() async {
        await takeSetupFile()
        await reload()
        await sync()
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(5))
            if Task.isCancelled { return }
            await sync(quiet: true)
        }
    }

    // Setup

    func pair(_ p: Pairing) async throws {
        var config = try SyncConfig(endpoint: p.endpoint, vault: p.vault)
        let access = try SyncAccess(p, config: &config)
        // Each remote vault gets its own folder. Notes never mix with the samples or another server's.
        let folder = claimFolder(config)
        config.folder = folder
        await flush()
        let notebook = try Notebook(root: documents.appending(path: folder), removed: support.appending(path: "Removed"))
        // The old address goes first, so an interrupted setup never sends it the new token.
        await disconnect()
        try access.save()
        try JSONEncoder().encode(config).write(to: support.appending(path: "sync.json"), options: .atomic)
        await show(notebook)
        link = config
        connect()
        await sync()
    }
    func disconnect() async {
        try? SyncAccess.clear()
        for file in ["sync.json", "sync-state.json", "sync-status.json"] { try? FileManager.default.removeItem(at: support.appending(path: file)) }
        soon?.cancel()
        client = nil
        link = nil
        report = SyncReport()
    }
    /// Which server each folder belongs to. A folder of unknown origin is left alone.
    private func claimFolder(_ config: SyncConfig) -> String {
        var owners = UserDefaults.standard.dictionary(forKey: "owners") as? [String: String] ?? [:]
        if let old = link { owners[old.folder ?? old.vault] = old.owner }
        let here = config.owner
        var name = config.vault
        for n in 2... {
            let taken = FileManager.default.fileExists(atPath: documents.appending(path: name).path)
            if owners[name] == here || (owners[name] == nil && !taken) { break }
            name = "\(config.vault) \(n)"
        }
        owners[name] = here
        UserDefaults.standard.set(owners, forKey: "owners")
        return name
    }
    private func show(_ notebook: Notebook) async {
        self.notebook = notebook
        loaded = false
        UserDefaults.standard.set(name, forKey: "folder")
        workspace = Workspace(name)
        workspace.model = self
        rows = []
        revision += 1
        await reload()
    }
    /// hematite-setup.json next to the vaults, from the Files app or a script.
    /// It holds the token, so it goes as soon as it has been read.
    private func takeSetupFile() async {
        let file = documents.appending(path: "hematite-setup.json")
        guard let data = try? Data(contentsOf: file) else { return }
        try? FileManager.default.removeItem(at: file)
        await attempt {
            guard let p = try? JSONDecoder().decode(Pairing.self, from: data) else { throw Notebook.Failure("hematite-setup.json needs endpoint, vault and token.") }
            try await self.pair(p)
        }
    }
}
