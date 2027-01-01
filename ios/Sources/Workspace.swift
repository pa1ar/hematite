import Observation
import SwiftUI

struct NoteTab: Codable, Identifiable, Equatable {
    var id = UUID()
    var path: String?
    var back: [String?] = []
    var forward: [String?] = []
}

protocol SideView: RawRepresentable<String>, CaseIterable, Hashable { var symbol: String { get } }
enum LeftView: String, SideView {
    case files = "Files", bookmarks = "Bookmarks", properties = "All properties", tags = "Tags", search = "Search"
    var symbol: String {
        switch self { case .files: "folder"; case .bookmarks: "bookmark"; case .properties: "archivebox"; case .tags: "tag"; case .search: "magnifyingglass" }
    }
}
enum RightView: String, SideView {
    case calendar = "Calendar", outline = "Outline", links = "Outgoing links", backlinks = "Backlinks"
    var symbol: String {
        switch self { case .calendar: "calendar"; case .outline: "list.bullet"; case .links: "arrow.turn.up.right"; case .backlinks: "arrow.turn.down.left" }
    }
}
enum NoteOrder: String, Codable, CaseIterable {
    case name = "Name, A to Z", reversed = "Name, Z to A", newest = "Newest change first", oldest = "Oldest change first"
}

/// Open tabs, their history and the sidebars. Remembered per vault.
@MainActor @Observable
final class Workspace {
    enum Side { case none, left, right }
    private struct Saved: Codable {
        var tabs: [NoteTab]
        var current: UUID
        var recents: [String]
        var folders: Set<String>
        var order: NoteOrder?
        var bookmarks: [String]?
        var left, right: String?
    }

    private(set) var tabs: [NoteTab]
    private(set) var current: UUID
    private(set) var recents: [String] = []
    private(set) var document: Document?
    var folders: Set<String> = [] { didSet { keep() } }
    var order = NoteOrder.name { didSet { keep() } }
    private(set) var bookmarks: [String] = []
    private(set) var side = Side.none
    /// The sidebar on screen. It outlives `side` until the page has covered it.
    private(set) var shown = Side.none
    /// What each sidebar shows. A closed sidebar does not exist, so it cannot remember.
    var left = LeftView.files { didSet { keep() } }
    var right = RightView.backlinks { didSet { keep() } }
    var query = ""
    /// The row the file list should bring into view.
    var revealed: String?
    @ObservationIgnored weak var model: AppModel?
    private let key: String
    private let isNew: Bool

    init(_ folder: String) {
        key = "workspace.\(folder)"
        if let data = UserDefaults.standard.data(forKey: key), let saved = try? JSONDecoder().decode(Saved.self, from: data), saved.tabs.contains(where: { $0.id == saved.current }) {
            (tabs, current, isNew) = (saved.tabs, saved.current, false)
            (recents, folders, order, bookmarks) = (saved.recents, saved.folders, saved.order ?? .name, saved.bookmarks ?? [])
            left = saved.left.flatMap(LeftView.init) ?? .files
            right = saved.right.flatMap(RightView.init) ?? .backlinks
        } else {
            let tab = NoteTab()
            (tabs, current, isNew) = ([tab], tab.id, true)
        }
    }
    private func keep() {
        let saved = Saved(tabs: tabs, current: current, recents: recents, folders: folders, order: order, bookmarks: bookmarks, left: left.rawValue, right: right.rawValue)
        UserDefaults.standard.set(try? JSONEncoder().encode(saved), forKey: key)
    }

    private var index: Int { tabs.firstIndex { $0.id == current } ?? 0 }
    var tab: NoteTab { tabs[index] }

    /// Runs once the notes are known. The sample opens on a note worth reading.
    func start(notes: [Core.Row]) {
        guard document == nil else { return }
        let welcome = "Expeditions/The sound of ice.md"
        if isNew, recents.isEmpty, tab.path == nil, key == "workspace.\(AppModel.sample)", notes.contains(where: { $0.path == welcome }) { tabs[index].path = welcome }
        show()
    }
    /// Saves the open note. False keeps it on screen, because its text exists nowhere else.
    func leave() async -> Bool { await document?.finish() ?? true }

    func open(_ path: String, newTab: Bool = false, edit: Document.Focus? = nil, heading: String? = nil) async {
        guard await leave() else { return }
        if newTab { add(NoteTab(path: path)) }
        else if tab.path != path {
            if tab.path != nil { tabs[index].back.append(tab.path) }
            tabs[index].forward = []
            tabs[index].path = path
        }
        show()
        // The note is there before the sidebar steps aside, so the page slides in finished.
        await document?.load()
        slide(.none)
        if let edit { document?.begin(edit) }
        if let heading { document?.jump(to: heading) }
    }
    func slide(_ to: Side) {
        guard side != to else { return }
        slide(to, with: UIAccessibility.isReduceMotionEnabled ? nil : .ease)
    }
    func slide(_ to: Side, with animation: Animation?, and also: () -> Void = {}) {
        if to != .none { shown = to }
        withAnimation(animation, completionCriteria: .logicallyComplete) { side = to; also() } completion: { if self.side == .none { self.shown = .none } }
    }
    /// A finger uncovers a sidebar before it is open.
    func pulled(_ x: CGFloat) { if x != 0 { shown = x > 0 ? .left : .right } }
    func show(left view: LeftView) async { if await leave() { left = view; slide(.left) } }
    func show(right view: RightView) async { if await leave() { right = view; slide(.right) } }
    func search(_ text: String) async {
        query = text
        await show(left: .search)
    }
    func reveal(_ path: String) {
        unfold(path)
        left = .files
        revealed = path
        slide(.left)
    }
    private func unfold(_ path: String) {
        var folder = Notebook.folder(path)
        while !folder.isEmpty { folders.insert(folder); folder = Notebook.folder(folder) }
    }
    func bookmark(_ path: String) {
        if bookmarks.contains(path) { bookmarks.removeAll { $0 == path } } else { bookmarks.append(path) }
        keep()
    }
    func back() async {
        guard !tab.back.isEmpty, await leave() else { return }
        let i = index
        tabs[i].forward.append(tabs[i].path)
        tabs[i].path = tabs[i].back.removeLast()
        show(again: true)
    }
    func forward() async {
        guard !tab.forward.isEmpty, await leave() else { return }
        let i = index
        tabs[i].back.append(tabs[i].path)
        tabs[i].path = tabs[i].forward.removeLast()
        show(again: true)
    }

    func select(_ id: UUID) async {
        guard id != current, await leave() else { return }
        current = id
        show(again: true)
    }
    func step(_ by: Int) async {
        let next = index + by
        if tabs.indices.contains(next) { await select(tabs[next].id) }
    }
    func newTab() async {
        guard await leave() else { return }
        add(NoteTab())
        show()
    }
    private func add(_ tab: NoteTab) {
        tabs.insert(tab, at: index + 1)
        current = tab.id
    }
    func close(_ id: UUID) async {
        guard let at = tabs.firstIndex(where: { $0.id == id }) else { return }
        if id == current {
            guard await leave() else { return }
            if tabs.count == 1 { tabs.append(NoteTab()) }
            current = tabs[at + 1 < tabs.count ? at + 1 : at - 1].id
        }
        tabs.removeAll { $0.id == id }
        show(again: true)
    }
    func closeAll(except kept: UUID? = nil) async {
        guard await leave() else { return }
        let rest = tabs.filter { $0.id == kept }
        tabs = rest.isEmpty ? [NoteTab()] : rest
        current = tabs[0].id
        show(again: true)
    }

    func moved(_ old: String, to new: String) {
        let follow: (String?) -> String? = { $0 == old ? new : $0 }
        for i in tabs.indices {
            tabs[i].path = follow(tabs[i].path)
            tabs[i].back = tabs[i].back.map(follow)
            tabs[i].forward = tabs[i].forward.map(follow)
        }
        recents = recents.map { $0 == old ? new : $0 }
        bookmarks = bookmarks.map { $0 == old ? new : $0 }
        keep()
    }
    func removed(_ path: String) {
        for i in tabs.indices {
            tabs[i].back.removeAll { $0 == path }
            tabs[i].forward.removeAll { $0 == path }
            if tabs[i].path == path { tabs[i].path = nil }
        }
        recents.removeAll { $0 == path }
        bookmarks.removeAll { $0 == path }
        show()
    }

    /// Where each note was left, for the way back to it.
    private var places: [String: CGFloat] = [:]
    private func show(again: Bool = false) {
        defer { keep() }
        if let old = document, let editor = old.editor { places[old.path] = editor.place }
        guard let path = tab.path, let model else { document = nil; return }
        recents.removeAll { $0 == path }
        recents.insert(path, at: 0)
        recents = Array(recents.prefix(50))
        if document?.path != path { document = Document(path, in: model, place: again ? places[path] : nil) }
        if model.prefs.autoReveal { unfold(path); revealed = path }
    }
}
