import Observation
import SwiftUI

/// The note on screen: what the file says, what was typed since, and its links.
@MainActor @Observable
final class Document {
    enum Focus: Equatable { case title, body, end, line(Int) }

    private(set) var path: String
    private(set) var blocks: [MarkdownBlock] = []
    private(set) var properties: [NoteProperty] = []
    private(set) var facts: Core.Facts?
    private(set) var mentions: [(path: String, places: [Core.Mention])] = []
    private(set) var loaded = false
    private(set) var missing = false
    private(set) var editing = false
    /// Decided when the note opens, so a heading being typed does not move the page.
    private(set) var showsTitle = true
    /// The properties block as it stands in the file. The live editor leaves it to the card above the text.
    private(set) var front = ""
    /// What is being typed after a slash or after [[, and where.
    struct Typed: Equatable {
        enum Kind { case command, link }
        let kind: Kind, query: String, range: NSRange
        var caret: CGRect
    }
    var typed: Typed?
    /// Return takes the first thing in the menu at the cursor.
    @ObservationIgnored var take: (() -> Void)?
    /// Typing into the properties.
    @ObservationIgnored private(set) var fields: PropertyFields!
    /// 0 for formatting, 1 for inserting. They stand where the keyboard was.
    var panel: Int?
    /// Heading level of the line with the cursor.
    var level = 0
    /// The block the reader should scroll to.
    var target: Int?
    var draft = "" { didSet { if editing, draft != oldValue { saveSoon() } } }

    /// The part of the note the editor shows.
    var text: String {
        get { model.prefs.source ? draft : String(draft[String.Index(utf16Offset: front.utf16.count, in: draft)...]) }
        set { draft = model.prefs.source ? newValue : front + newValue }
    }
    /// Everything through the closing line of the properties, or nothing.
    static func front(of text: String) -> String {
        let lines = text.utf8.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
        let isFence = { (l: Substring.UTF8View) in String(l)?.trimmingCharacters(in: .whitespaces) == "---" }
        guard lines.count > 1, isFence(lines[0]), let end = lines.dropFirst().firstIndex(where: isFence) else { return "" }
        let stop = end + 1 < lines.count ? lines[end + 1].startIndex : text.endIndex
        return String(text[..<stop])
    }

    /// Where the cursor goes as soon as the page is on screen.
    @ObservationIgnored private var focus: Focus?
    func takeFocus() {
        guard editing, let focus, let editor, editor.window != nil else { return }
        self.focus = nil
        editor.start(focus)
    }
    /// How far down the page was when it was left.
    @ObservationIgnored var place: CGFloat?
    /// The page on screen.
    @ObservationIgnored weak var editor: EditorView?
    @ObservationIgnored private unowned let model: AppModel
    @ObservationIgnored private let notebook: Notebook
    @ObservationIgnored private var saved = ""
    @ObservationIgnored private var autosave: Task<Void, Never>?
    @ObservationIgnored private var writing: Task<(any Error)?, Never>?

    init(_ path: String, in model: AppModel, place: CGFloat? = nil) {
        self.place = place
        self.path = path
        self.model = model
        notebook = model.notebook
        fields = PropertyFields(self, model)
    }

    func load() async {
        let (before, asked) = (saved, path)
        let text = try? await notebook.read(asked)
        // An edit in progress wins the screen. Saving keeps the other version.
        guard draft == saved, saved == before, asked == path else { return }
        guard let text else { missing = !editing; loaded = true; return }
        missing = false
        if !loaded || text != saved {
            saved = text
            draft = text
            parse()
            loaded = true
        }
        facts = try? await notebook.facts(asked)
        mentions = (try? await notebook.mentions(asked)) ?? []
    }
    private func parse() {
        front = Self.front(of: draft)
        blocks = MarkdownBlock.parse(draft)
        properties = NoteProperty.parse(draft)
        if !editing { showsTitle = !repeatsTitle }
    }
    /// Notes made on the Mac start with their own name as a heading.
    private var repeatsTitle: Bool { blocks.first.map { $0.kind == .heading(1) && $0.text == Notebook.title(path) } ?? false }

    func begin(_ focus: Focus) {
        guard !editing, loaded, !missing else { return }
        self.focus = focus == .title && !showsTitle ? .body : focus
        editing = true
        takeFocus()
    }
    /// A tap on the page has already placed the cursor.
    func began(in view: EditorView) {
        guard view === editor, !editing, loaded, !missing else { return }
        editing = true
    }
    /// A property took the keyboard, or is about to.
    func edit() { if !editing { editing = true } }
    var frontLines: Int { front.utf8.count { $0 == 10 } }
    /// Shows or hides the Markdown marks and keeps the same lines on screen.
    func turnSource() {
        let skip = model.prefs.source ? 0 : frontLines
        if let editor {
            target = editor.topLine.map { $0 + skip }
            let line = editor.caretLine + skip
            if editing { focus = .line(model.prefs.source ? max(0, line - frontLines) : line) }
        }
        model.prefs.source.toggle()
    }
    /// Ends the editing. A failed save keeps the editor and the text open.
    @discardableResult
    func finish() async -> Bool {
        await fields.settle()
        await editor?.commitTitle()
        guard await save() else { return false }
        if editing {
            // Before the view goes. A keyboard leaving in the middle of an update drops that update.
            editor?.letGo()
            editing = false
            (typed, panel) = (nil, nil)
            parse()
        }
        return true
    }
    private func saveSoon() {
        autosave?.cancel()
        autosave = Task {
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled { await save() }
        }
    }
    /// Writes run one after another. Quiet when a sync asks, which happens every few seconds.
    @discardableResult
    func save(quiet: Bool = false) async -> Bool {
        while let writing { _ = await writing.value }
        let (text, before) = (draft, saved)
        guard text != before else { return true }
        let error = await write {
            try await self.notebook.save(self.path, text, expected: before)
            self.saved = text
        }
        if let error {
            if !quiet { model.problem = error.localizedDescription }
            return false
        }
        await model.changed()
        return draft == text ? true : await save(quiet: quiet)
    }
    func move(to new: String) async throws -> String {
        while let writing { _ = await writing.value }
        let error = await write { self.path = try await self.notebook.move(self.path, to: new) }
        if let error { throw error }
        // The note may link to itself.
        if let text = try? await notebook.read(path), draft == saved { (saved, draft) = (text, text) }
        parse()
        return path
    }
    private func write(_ work: @escaping @MainActor () async throws -> Void) async -> (any Error)? {
        let task = Task { () -> (any Error)? in
            defer { writing = nil }
            do { try await work(); return nil } catch { return error }
        }
        writing = task
        return await task.value
    }

    /// Writes one property through the Mac's editor, which keeps every other byte.
    func set(_ p: NoteProperty, remove: Bool = false) async { await change { try await self.notebook.property($0, p.name, p.written, remove: remove) } }
    /// The same property with another kind of value, on the same lines.
    func reshape(_ p: NoteProperty) async {
        await change { text in
            let made = try await self.notebook.property("", p.name, p.written, remove: false)
            guard let next = NoteProperty.replacing(p.name, with: made, in: text) else { throw Notebook.Failure("This property can only be changed in the source.") }
            return next
        }
    }
    func rename(_ name: String, to new: String) async {
        await change { text in
            let made = try await self.notebook.property("", new, "x", remove: false)
            guard let next = NoteProperty.renaming(name, like: made, in: text) else { throw Notebook.Failure("Use a name without a colon or quotes.") }
            return next
        }
    }
    private func change(_ work: (String) async throws -> String) async {
        while true {
            let before = draft
            do {
                let next = try await work(before)
                guard draft == before else { continue } // typed meanwhile, so start from the new text
                draft = next
                parse()
                await save()
            } catch { model.problem = error.localizedDescription }
            return
        }
    }
    func toggle(_ line: Int) {
        guard let next = MarkdownBlock.toggleTask(in: draft, line: line) else { return }
        draft = next
        blocks = MarkdownBlock.parse(next)
        Task { await save() }
    }
    func jump(to heading: String) {
        let wanted = heading.trimmingCharacters(in: .whitespaces).lowercased()
        target = blocks.first { block in
            if case .heading = block.kind { block.text.lowercased() == wanted } else { false }
        }?.id
    }
    /// Follows a wiki link. Returns the name when there is no such note.
    func follow(_ link: String) async -> String? {
        let parts = link.split(separator: "#", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        let name = parts.first ?? "", heading = parts.count > 1 ? parts.last : nil
        if name.isEmpty {
            if let heading { jump(to: heading) }
            return nil
        }
        guard let found = try? await notebook.resolve(name, from: path) else { return name }
        await model.workspace.open(found, heading: heading)
        return nil
    }
}
