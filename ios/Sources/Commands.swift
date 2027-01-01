import Observation
import SwiftUI

/// What is on top of the page. Commands, menus and buttons all ask here.
@MainActor @Observable
final class Stage {
    enum Sheet: Identifiable, Equatable {
        case settings, switcher, tabs, vaults, move(String), merge(String)
        var id: String { "\(self)" }
    }
    enum Pane { case commands, templates }
    var sheet: Sheet?
    var pane: Pane?
    var naming: String?
    var doomed: String?
    /// The folder a new folder goes into.
    var folderIn: String?
    var presenting = false
    /// How far the page is pulled down past its top.
    var pull: CGFloat = 0
    static let enough: CGFloat = 64

    /// The finger let go.
    func release() {
        if pull >= Self.enough { open(.commands) }
        pull = 0
    }
    func open(_ pane: Pane) { withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : .snappy(duration: 0.25)) { self.pane = pane } }
    func close() { withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : .snappy(duration: 0.2)) { pane = nil } }
}

/// One thing the app can do. The pane, the slash menu and the keyboard panels share this list.
struct Command: Identifiable {
    enum Need { case app, note, text }
    let id, title, symbol: String
    let need: Need
    let run: @MainActor () async -> Void

    /// Every word has to appear. Names that start with the query come first.
    @MainActor static func match(_ all: [Command], _ query: String) -> [Command] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return all }
        let words = q.split(separator: " ")
        return all.enumerated().compactMap { i, c -> (Int, Int, Command)? in
            let title = c.title.lowercased()
            guard words.allSatisfy({ title.contains($0) }) else { return nil }
            let rank = title.hasPrefix(q) ? 0 : title.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains { $0.hasPrefix(words[0]) } ? 1 : 2
            return (rank, i, c)
        }
        .sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map(\.2)
    }
}

extension AppModel {
    var templates: [String] { rows.map(\.path).filter { $0.hasPrefix(prefs.templateFolder + "/") } }

    /// Pins first, then what was used lately, then the rest.
    func ordered(_ all: [Command]) -> [Command] {
        let first = prefs.pinned + prefs.recent.filter { !prefs.pinned.contains($0) }
        let known = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        return first.compactMap { known[$0] } + all.filter { !first.contains($0.id) }
    }
    func run(_ command: Command, from stage: Stage) {
        prefs.recent = Array(([command.id] + prefs.recent.filter { $0 != command.id }).prefix(6))
        // Templates are the second page of the same pane.
        if command.id == "template" { return stage.open(.templates) }
        stage.close()
        // The pane took the keyboard. The editor gets it back before the command looks for it.
        if let document = workspace.document, document.editing { document.editor?.becomeFirstResponder() }
        Task { await command.run() }
    }
    func run(_ id: String, from stage: Stage) {
        guard let command = commands(stage).first(where: { $0.id == id }) else { return }
        Task { await command.run() }
    }
    /// Opens the editor first when the note is only being read.
    func write(_ work: @escaping @MainActor (EditorView) -> Void) async {
        guard let document = workspace.document, !document.missing else { return }
        await document.load()
        if !document.editing { document.begin(.end) }
        for _ in 0..<50 {
            if let editor = document.editor, editor.window != nil {
                if !editor.isFirstResponder { editor.becomeFirstResponder() }
                return work(editor)
            }
            try? await Task.sleep(for: .milliseconds(20))
        }
    }
    func insertTemplate(_ path: String) async {
        guard let document = workspace.document else { return }
        await attempt {
            let text = Template.render(try await self.notebook.read(path), title: Notebook.title(document.path))
            let front = Document.front(of: text)
            await self.write { $0.insertText(String(text.dropFirst(front.count)).trimmingCharacters(in: .newlines)) }
            let known = Set(document.properties.map { $0.name.lowercased() })
            for p in NoteProperty.parse(front) where !known.contains(p.name.lowercased()) { await document.set(p) }
        }
    }

    func commands(_ stage: Stage) -> [Command] {
        let space = workspace
        let document = space.document.flatMap { $0.missing ? nil : $0 }
        var all: [Command] = []
        func add(_ id: String, _ title: String, _ symbol: String, _ need: Command.Need = .app, _ run: @escaping @MainActor () async -> Void) {
            if need == .app || document != nil { all.append(Command(id: id, title: title, symbol: symbol, need: need, run: run)) }
        }
        func text(_ id: String, _ title: String, _ symbol: String, _ work: @escaping @MainActor (EditorView) -> Void) {
            add(id, title, symbol, .text) { await self.write(work) }
        }
        add("template", "Insert template", "doc.on.doc", .text) { stage.open(.templates) }
        add("new", "Create new note", "square.and.pencil") { await self.createUntitled() }
        add("find", "Go to note", "magnifyingglass") { stage.sheet = .switcher }
        add("daily", "Open today’s daily note", "calendar") { await self.openDay(.now) }
        add("weekly", "Open this week’s note", "calendar.badge.clock") { await self.openWeek(.now) }
        add("reveal", "Show current note in files", "scope", .note) { if let document, await space.leave() { space.reveal(document.path) } }
        add("property", "Add property", "plus.circle", .note) { document?.fields.begin(.name(nil)) }
        add("aliases", "Add alias", "person.text.rectangle", .note) { document?.fields.begin(adding: "aliases") }
        add("tags", "Add tag", "tag", .note) { document?.fields.begin(adding: "tags") }
        if let document {
            add("read", document.editing ? "Switch to reading" : "Switch to editing", document.editing ? "book" : "pencil.line", .note) {
                if document.editing { await document.finish() } else { document.begin(.end) }
            }
            add("source", prefs.source ? "Hide Markdown marks" : "Show Markdown source", "chevron.left.forwardslash.chevron.right", .note) {
                document.turnSource()
            }
            add("search", "Find in note", "doc.text.magnifyingglass", .note) { await self.write { $0.findInteraction?.presentFindNavigator(showingReplace: false) } }
            add("rename", "Rename note", "pencil", .note) { stage.naming = document.path }
            add("move", "Move note to…", "folder", .note) { stage.sheet = .move(document.path) }
            add("merge", "Merge note with…", "arrow.triangle.merge", .note) { stage.sheet = .merge(document.path) }
            let marked = space.bookmarks.contains(document.path)
            add("bookmark", marked ? "Remove bookmark" : "Bookmark note", marked ? "bookmark.slash" : "bookmark", .note) { space.bookmark(document.path) }
            add("copy", "Copy as Markdown", "doc.on.clipboard", .note) { UIPasteboard.general.string = document.draft }
            add("present", "Start presentation", "play.rectangle", .note) { if await space.leave() { stage.presenting = true } }
            add("delete", "Delete note", "trash", .note) { stage.doomed = document.path }
        }
        text("format.bold", "Bold", "bold") { $0.apply(.bold) }
        text("format.italic", "Italic", "italic") { $0.apply(.italic) }
        text("format.strike", "Strikethrough", "strikethrough") { $0.apply(.strike) }
        text("format.code", "Inline code", "chevron.left.forwardslash.chevron.right") { $0.apply(.code) }
        text("format.highlight", "Highlight", "highlighter") { $0.apply(.highlight) }
        for n in 1...5 { text("heading.\(n)", "Heading \(n)", "\(n).square") { $0.apply(.heading(n)) } }
        text("heading.0", "Body text", "text.alignleft") { $0.apply(.plain) }
        text("list.task", "Task list", "checklist") { $0.apply(.task) }
        text("list.bullet", "Bullet list", "list.bullet") { $0.apply(.bullet) }
        text("list.number", "Numbered list", "list.number") { $0.apply(.number) }
        text("list.indent", "Indent", "increase.indent") { $0.indent(true) }
        text("list.outdent", "Outdent", "decrease.indent") { $0.indent(false) }
        text("link", "Link to a note", "link") { $0.beginLink() }
        text("link.web", "Insert web link", "arrow.up.right.square") { $0.insertWebLink() }
        text("insert.table", "Insert table", "tablecells") { $0.insertBlock("| Column | Column |\n| --- | --- |\n|  |  |", caret: 2, select: 6) }
        text("insert.callout", "Insert callout", "exclamationmark.bubble") { $0.insertBlock("> [!note] Title\n> ", caret: 10, select: 5) }
        text("insert.quote", "Quote", "text.quote") { $0.apply(.quote) }
        text("insert.code", "Insert code block", "curlybraces") { $0.insertBlock("```\n\n```", caret: 4) }
        text("insert.rule", "Insert divider", "minus") { $0.insertBlock("---\n", caret: 4) }
        text("insert.footnote", "Insert footnote", "textformat.superscript") { $0.insertFootnote() }
        text("insert.date", "Insert date", "calendar") { $0.insertText(Days.day(.now)) }
        text("insert.time", "Insert time", "clock") { $0.insertText(Days.format(.now, "HH:mm")) }
        text("line.up", "Move line up", "arrow.up.to.line") { $0.moveLine(-1) }
        text("line.down", "Move line down", "arrow.down.to.line") { $0.moveLine(1) }
        text("line.select", "Select line", "character.cursor.ibeam") { $0.selectLine() }
        text("line.delete", "Delete line", "trash") { $0.deleteLine() }
        add("tab.new", "New tab", "plus.square.on.square") { await space.newTab() }
        add("tab.close", "Close tab", "xmark.square") { await space.close(space.current) }
        if space.tabs.count > 1 {
            add("tab.others", "Close other tabs", "xmark") { await space.closeAll(except: space.current) }
            add("tab.all", "Show all tabs", "square.on.square") { stage.sheet = .tabs }
        }
        if !space.tab.back.isEmpty { add("back", "Go back", "chevron.left") { await space.back() } }
        if !space.tab.forward.isEmpty { add("forward", "Go forward", "chevron.right") { await space.forward() } }
        for view in LeftView.allCases { add("left.\(view.rawValue)", "Show \(view.rawValue.lowercased())", view.symbol) { await space.show(left: view) } }
        for view in RightView.allCases { add("right.\(view.rawValue)", "Show \(view.rawValue.lowercased())", view.symbol) { await space.show(right: view) } }
        add("folder", "Create new folder", "folder.badge.plus") { stage.folderIn = "" }
        if config != nil { add("sync", "Sync now", "arrow.triangle.2.circlepath") { await self.sync() } }
        for name in vaults where name != self.name { add("vault.\(name)", "Open vault: \(name)", "tray") { await self.open(vault: name) } }
        add("settings", "Open settings", "gearshape") { stage.sheet = .settings }
        return all
    }
    /// The slash menu puts templates first, then blocks and links, then styles, then everything else.
    func slashCommands(_ stage: Stage) -> [Command] {
        let all = commands(stage).filter { $0.id != "template" }
        return templates.map { path in Command(id: "template:" + path, title: "Template: " + Notebook.title(path), symbol: "doc.on.doc", need: .text) { await self.insertTemplate(path) } }
            + ["insert.", "link", "list.", "heading.", "format.", "line."].flatMap { kind in all.filter { $0.need == .text && $0.id.hasPrefix(kind) } }
            + all.filter { $0.need != .text }
    }
}
