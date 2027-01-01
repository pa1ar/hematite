import SwiftUI

/// Files, bookmarks, properties, tags or a search through the text.
struct LeftSidebar: View {
    @Environment(AppModel.self) private var model
    @Environment(Stage.self) private var stage
    let actions: NoteActions
    @State private var hits: [Core.Row] = []
    @State private var labels: [Core.Labels] = []
    @State private var open: Set<String> = []
    @State private var filter = ""
    @FocusState private var typing: Bool
    private var workspace: Workspace { model.workspace }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            vault
            switch workspace.left {
            case .files: files
            case .bookmarks: bookmarks
            case .properties: groups(byProperty, empty: "No note has properties yet.", symbol: "archivebox")
            case .tags: groups(byTag, empty: "No note has tags yet.", symbol: "tag")
            case .search: search
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(alignment: .bottom) { bottom }
        .onChange(of: workspace.side) { _, side in if side != .left { typing = false } }
        .task(id: model.revision) { labels = (try? await model.notebook.labels()) ?? [] }
    }

    private var vault: some View {
        Menu {
            ForEach(model.vaults, id: \.self) { name in
                Button { Task { await model.open(vault: name) } } label: {
                    if name == model.name { Text(name); Text("\(model.rows.count) notes, \(model.folders.count) folders"); Image(systemName: "checkmark") } else { Text(name) }
                }
            }
            Divider()
            Button("Manage vaults…", systemImage: "tray.2") { stage.sheet = .vaults }
            Button("Settings", systemImage: "gearshape") { stage.sheet = .settings }
        } label: {
            HStack(spacing: 8) {
                Text(model.name).font(.headline).foregroundStyle(.ink).lineLimit(1)
                Image(systemName: "chevron.down").font(.caption2.weight(.bold)).foregroundStyle(.muted).frame(width: 20, height: 20).background(.rule, in: .circle)
            }
            .frame(height: Metrics.target)
            .contentShape(.rect)
        }
        .menuOrder(.fixed)
        .tint(.ink)
        .padding(.horizontal, 20)
        .accessibilityLabel("Vault \(model.name)")
    }

    private var files: some View {
        let wanted = model.prefs.showFilter ? filter.trimmingCharacters(in: .whitespaces) : ""
        let found = model.rows.map(\.path).filter { wanted.isEmpty || Notebook.title($0).localizedCaseInsensitiveContains(wanted) }
        let extra = wanted.isEmpty ? model.folders : []
        let tree = FileTree(found, folders: extra, open: wanted.isEmpty ? workspace.folders : FileTree.folders(found), order: workspace.order, dates: model.dates)
        return VStack(spacing: 0) {
            if model.prefs.showFilter { SearchLine(prompt: "Search names", text: $filter, focus: $typing).padding(.horizontal, 20) }
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(tree.rows) { row in
                            if row.isFolder { folder(row) } else { note(row) }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, model.prefs.showFilter ? 8 : 0)
                }
                .scrollDismissesKeyboard(.immediately)
                .contentMargins(.bottom, Metrics.bar, for: .scrollContent)
                .onChange(of: workspace.revealed, initial: true) { _, path in
                    guard let path else { return }
                    workspace.revealed = nil
                    Task { withAnimation { scroll.scrollTo(path, anchor: .center) } }
                }
            }
            .overlay { if model.loaded, tree.rows.isEmpty { Text(wanted.isEmpty ? "No notes yet" : "No name matches").foregroundStyle(.muted) } }
        }
    }
    private func folder(_ row: FileTree.Row) -> some View {
        let open = workspace.folders.contains(row.path)
        return Button {
            withAnimation(.snappy(duration: 0.2)) { if open { workspace.folders.remove(row.path) } else { workspace.folders.insert(row.path) } }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.muted).rotationEffect(.degrees(open ? 90 : 0)).frame(width: 12)
                Text(row.name).lineLimit(1)
            }
            .row(depth: row.depth)
        }
        .buttonStyle(.plain)
        .accessibilityValue(open ? "Expanded" : "Collapsed")
        .contextMenu {
            Button("New note here", systemImage: "square.and.pencil") { create(in: row.path) }
            Button("New folder here", systemImage: "folder.badge.plus") { stage.folderIn = row.path }
            if !model.rows.contains(where: { $0.path.hasPrefix(row.path + "/") }), !model.folders.contains(where: { $0.hasPrefix(row.path + "/") }) {
                Button("Delete empty folder", systemImage: "trash", role: .destructive) { Task { await model.removeFolder(row.path) } }
            }
        }
    }
    private func note(_ row: FileTree.Row) -> some View {
        name(row.path, depth: row.depth, inset: 20)
    }
    /// A note in any of the lists, with everything that can be done to it.
    private func name(_ path: String, depth: Int = 0, inset: CGFloat = 0) -> some View {
        let current = workspace.document?.path == path
        return Button { go(path) } label: {
            Text(Notebook.title(path)).lineLimit(1).truncationMode(.middle).padding(.leading, inset).row(depth: depth)
                .background(current ? Color.rule : .clear, in: .rect(cornerRadius: 14))
                .overlay(alignment: .leading) {
                    HStack(spacing: 18 - 1) { ForEach(0..<depth, id: \.self) { _ in Rectangle().fill(.rule).frame(width: 1) } }.padding(.leading, 14)
                }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(current ? .isSelected : [])
        .contextMenu {
            Button("Open in new tab", systemImage: "plus.square.on.square") { Task { await workspace.open(path, newTab: true) } }
            let marked = workspace.bookmarks.contains(path)
            Button(marked ? "Remove bookmark" : "Bookmark", systemImage: marked ? "bookmark.slash" : "bookmark") { workspace.bookmark(path) }
            actions.buttons(path)
        }
    }

    private var bookmarks: some View {
        list(empty: workspace.bookmarks.isEmpty ? "Bookmark a note from its menu and it stays here." : nil) {
            ForEach(workspace.bookmarks, id: \.self) { name($0) }
        }
    }
    private typealias Group = (name: String, notes: [String])
    private var byTag: [Group] { group(labels.flatMap { n in n.tags.map { ($0, n.path) } }) }
    private var byProperty: [Group] { group(labels.flatMap { n in n.properties.map { ($0.name, n.path) } }) }
    private func group(_ all: [(String, String)]) -> [Group] {
        Dictionary(grouping: all, by: \.0).map { ($0.key, Set($0.value.map(\.1)).sorted { Notebook.title($0).localizedStandardCompare(Notebook.title($1)) == .orderedAscending }) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    private func groups(_ all: [Group], empty: String, symbol: String) -> some View {
        list(empty: all.isEmpty ? empty : nil) {
            ForEach(all, id: \.name) { g in
                let id = symbol + g.name, shown = open.contains(id)
                Button { withAnimation(.snappy(duration: 0.2)) { if shown { open.remove(id) } else { open.insert(id) } } } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.muted).rotationEffect(.degrees(shown ? 90 : 0)).frame(width: 12)
                        Text(g.name).lineLimit(1)
                        Spacer()
                        Text("\(g.notes.count)").font(.footnote).monospacedDigit().foregroundStyle(.muted).padding(.trailing, 8)
                    }
                    .row(depth: 0)
                }
                .buttonStyle(.plain)
                .accessibilityValue(shown ? "Expanded" : "Collapsed")
                if shown { ForEach(g.notes, id: \.self) { name($0, depth: 1, inset: 20) } }
            }
        }
    }
    private func list(empty: String?, @ViewBuilder _ content: () -> some View) -> some View {
        ScrollView { LazyVStack(alignment: .leading, spacing: 0, content: content).padding(.horizontal, 12) }
            .contentMargins(.bottom, Metrics.bar, for: .scrollContent)
            .overlay { if let empty { Text(empty).foregroundStyle(.muted).multilineTextAlignment(.center).padding(40) } }
    }

    private var query: String { workspace.query }
    private var search: some View {
        VStack(alignment: .leading, spacing: 0) {
            SearchLine(prompt: "Search all text", text: Bindable(workspace).query, focus: $typing).padding(.horizontal, 20)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if !query.isEmpty { Text(hits.count == 1 ? "1 note" : "\(hits.count) notes").font(.footnote).foregroundStyle(.muted).padding(.horizontal, 20).padding(.vertical, 6) }
                    ForEach(hits) { NoteRow(row: $0, open: go) }
                }
            }
            .scrollDismissesKeyboard(.immediately)
            .contentMargins(.bottom, Metrics.bar, for: .scrollContent)
        }
        .task(id: [query, "\(model.revision)"]) {
            let text = query.trimmingCharacters(in: .whitespaces)
            hits = text.isEmpty ? [] : (try? await model.notebook.rows(text)) ?? []
        }
    }

    private var bottom: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                ViewPicker(selection: Binding { workspace.left } set: { workspace.left = $0; typing = $0 == .search })
                if workspace.left == .files {
                    Menu {
                        Toggle("Show search field", systemImage: "magnifyingglass", isOn: Bindable(model).prefs.showFilter)
                        if workspace.folders.isEmpty {
                            Button("Expand all", systemImage: "chevron.down.2") { workspace.folders = model.folders }
                        } else {
                            Button("Collapse all", systemImage: "chevron.up.2") { workspace.folders = [] }
                        }
                        Toggle("Follow the open note", systemImage: "scope", isOn: Binding { model.prefs.autoReveal } set: { model.prefs.autoReveal = $0; if $0, let path = workspace.document?.path { workspace.reveal(path) } })
                        Menu("Sort", systemImage: "arrow.up.arrow.down") {
                            Picker("Sort", selection: Bindable(workspace).order) { ForEach(NoteOrder.allCases, id: \.self) { Text($0.rawValue) } }
                        }
                        Divider()
                        Button("New folder", systemImage: "folder.badge.plus") { stage.folderIn = "" }
                        Button("New note", systemImage: "square.and.pencil") { create(in: "") }
                    } label: { Glyph("ellipsis", size: 48) }
                        .menuOrder(.fixed)
                        .tint(.ink)
                        .accessibilityLabel("File options")
                        .glassEffect(.regular.interactive(), in: .circle)
                }
                Spacer()
                GlyphButton("Settings", "gearshape", size: 48) { stage.sheet = .settings }.glassEffect(.regular.interactive(), in: .circle)
            }
        }
        .padding(.horizontal, 16)
    }
    private func go(_ path: String) { Task { await workspace.open(path) } }
    private func create(in folder: String) { Task { await model.createUntitled(in: folder) } }
}
/// A quiet search field with a line under it.
private struct SearchLine: View {
    let prompt: String
    @Binding var text: String
    let focus: FocusState<Bool>.Binding
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(.muted)
            TextField(prompt, text: $text, prompt: Text(prompt).foregroundStyle(.muted)).focused(focus).foregroundStyle(.ink).autocorrectionDisabled().textInputAutocapitalization(.never).submitLabel(.search)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.muted).frame(width: 32, height: Metrics.target).contentShape(.rect) }.buttonStyle(.plain).accessibilityLabel("Clear")
            }
        }
        .frame(minHeight: Metrics.target)
        .overlay(alignment: .bottom) { Rectangle().fill(.rule).frame(height: 1) }
    }
}
private extension View {
    func row(depth: Int) -> some View {
        frame(maxWidth: .infinity, minHeight: Metrics.target, alignment: .leading)
            .padding(.leading, CGFloat(depth) * 18 + 8)
            .foregroundStyle(.ink)
            .contentShape(.rect)
    }
}

/// The visible rows of the folder tree, folders first.
struct FileTree {
    struct Row: Identifiable {
        let path, name: String
        let depth: Int
        let isFolder: Bool
        var id: String { (isFolder ? "/" : "") + path }
    }
    private(set) var rows: [Row] = []

    init(_ paths: [String], folders extra: Set<String> = [], open: Set<String>, order: NoteOrder, dates: [String: Date] = [:]) {
        let folders = Dictionary(grouping: Self.folders(paths).union(extra), by: Notebook.folder)
        let notes = Dictionary(grouping: paths, by: Notebook.folder)
        let up = { (a: String, b: String) in a.localizedStandardCompare(b) == .orderedAscending }
        let before = { (a: String, b: String) -> Bool in
            let byName = up(Notebook.title(a), Notebook.title(b))
            return switch order {
            case .name: byName
            case .reversed: up(Notebook.title(b), Notebook.title(a))
            case .newest: dates[a] == dates[b] ? byName : dates[a] ?? .distantPast > dates[b] ?? .distantPast
            case .oldest: dates[a] == dates[b] ? byName : dates[a] ?? .distantPast < dates[b] ?? .distantPast
            }
        }
        func walk(_ folder: String, _ depth: Int) {
            for f in (folders[folder] ?? []).sorted(by: { order == .reversed ? up($1, $0) : up($0, $1) }) {
                rows.append(Row(path: f, name: f.split(separator: "/").last.map(String.init) ?? f, depth: depth, isFolder: true))
                if open.contains(f) { walk(f, depth + 1) }
            }
            for n in (notes[folder] ?? []).sorted(by: before) {
                rows.append(Row(path: n, name: Notebook.title(n), depth: depth, isFolder: false))
            }
        }
        walk("", 0)
    }
    static func folders(_ paths: [String]) -> Set<String> {
        var out: Set<String> = []
        for path in paths {
            var folder = Notebook.folder(path)
            while !folder.isEmpty, out.insert(folder).inserted { folder = Notebook.folder(folder) }
        }
        return out
    }
}

/// The open note's place in time and among other notes, and how the sync is doing.
struct RightSidebar: View {
    @Environment(AppModel.self) private var model
    @Environment(Stage.self) private var stage

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let document = model.workspace.document {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Notebook.title(document.path)).font(.subheadline.weight(.semibold)).foregroundStyle(.ink).lineLimit(2)
                        Text("\(document.text.split { !$0.isLetter && !$0.isNumber && !"'’-_".contains($0) }.count) words, \(document.draft.count - document.front.count) characters").font(.footnote).monospacedDigit().foregroundStyle(.muted)
                    }
                    .padding(.vertical, 8)
                }
                if model.workspace.right == .calendar { CalendarView() }
                else if let document = model.workspace.document {
                    switch model.workspace.right {
                    case .backlinks: backlinks(document)
                    case .links: links(document)
                    default: outline(document)
                    }
                } else { hint("Open a note to see its links.") }
            }
            .padding(.horizontal, 16)
        }
        .contentMargins(.bottom, Metrics.bar, for: .scrollContent)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(alignment: .bottom) {
            GlassEffectContainer(spacing: 8) {
                HStack {
                    ViewPicker(selection: Bindable(model.workspace).right)
                    Spacer()
                    SyncButton { stage.sheet = .settings }.glassEffect(.regular.interactive(), in: .circle)
                }
            }
            .padding(.horizontal, 16)
        }
    }

    @ViewBuilder private func backlinks(_ document: Document) -> some View {
        header("Linked mentions", document.mentions.reduce(0) { $0 + $1.places.count })
        if document.mentions.isEmpty { hint("No other note links here yet.") }
        ForEach(document.mentions, id: \.path) { note in
            Button { open(note.path) } label: {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(Notebook.title(note.path)).foregroundStyle(.ink).lineLimit(1)
                        Spacer()
                        Text("\(note.places.count)").font(.footnote).monospacedDigit().foregroundStyle(.muted)
                    }
                    ForEach(Array(note.places.enumerated()), id: \.offset) { _, place in
                        Text(excerpt(place)).font(.footnote).foregroundStyle(.muted).lineLimit(4).multilineTextAlignment(.leading)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.paper, in: .rect(cornerRadius: 10))
                    }
                }
                .padding(.vertical, 8)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
    }
    private func excerpt(_ place: Core.Mention) -> AttributedString {
        // Long paragraphs are cut so the link stays in view.
        var before = String(place.before.trimmingPrefix(while: \.isWhitespace))
        if before.count > 70 { before = "…" + before.suffix(70).drop { $0 != " " } }
        var link = AttributedString(place.link)
        link.backgroundColor = .accent.opacity(0.28)
        link.foregroundColor = .ink
        return AttributedString(before) + link + AttributedString(place.after)
    }

    @ViewBuilder private func links(_ document: Document) -> some View {
        let found = document.facts?.relations.outgoing ?? [], missing = document.facts?.relations.missing ?? []
        header("Links", found.count)
        if found.isEmpty { hint("This note links nowhere yet.") }
        ForEach(found, id: \.self) { path in line(Notebook.title(path)) { open(path) } }
        if !missing.isEmpty {
            header("Not created yet", missing.count)
            ForEach(missing, id: \.self) { name in
                line(name, trailing: "plus") { Task { await model.create(name) } }.accessibilityHint("Creates the note")
            }
        }
    }
    @ViewBuilder private func outline(_ document: Document) -> some View {
        let headings = document.blocks.compactMap { b -> (MarkdownBlock, Int)? in if case .heading(let n) = b.kind { (b, n) } else { nil } }
        header("Outline", headings.count)
        if headings.isEmpty { hint("This note has no headings.") }
        ForEach(headings, id: \.0.id) { block, level in
            line(String(MarkdownBlock.inline(block.text).characters), depth: level - 1) {
                model.workspace.slide(.none)
                document.target = block.id
            }
        }
    }

    private func open(_ path: String) { Task { await model.workspace.open(path) } }
    private func line(_ text: String, depth: Int = 0, trailing: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(text).lineLimit(2).multilineTextAlignment(.leading)
                Spacer()
                if let trailing { Image(systemName: trailing).foregroundStyle(.muted) }
            }
            .foregroundStyle(.ink)
            .padding(.leading, CGFloat(depth) * 16)
            .frame(minHeight: Metrics.target)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
    private func header(_ text: String, _ count: Int) -> some View {
        HStack {
            Text(text).font(.subheadline.weight(.semibold)).foregroundStyle(.ink).accessibilityAddTraits(.isHeader)
            Spacer()
            Text("\(count)").font(.footnote).monospacedDigit().foregroundStyle(.muted)
        }
        .frame(minHeight: Metrics.target)
    }
    private func hint(_ text: String) -> some View { Text(text).font(.subheadline).foregroundStyle(.muted).padding(.vertical, 8) }
}

/// Names the view and switches it.
private struct ViewPicker<V: SideView>: View where V.AllCases: RandomAccessCollection {
    @Binding var selection: V
    var body: some View {
        Menu {
            Picker("View", selection: $selection) { ForEach(V.allCases, id: \.self) { Label($0.rawValue, systemImage: $0.symbol).tag($0) } }
        } label: {
            HStack(spacing: 8) {
                Text(selection.rawValue).font(.body.weight(.medium)).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(.muted)
            }
            .foregroundStyle(.ink)
            .padding(.horizontal, 18)
            .frame(height: 48)
            .contentShape(.capsule)
        }
        .tint(.ink)
        .glassEffect(.regular.interactive(), in: .capsule)
    }
}

/// One glance: is what I see the same as on the Mac?
private struct SyncButton: View {
    @Environment(AppModel.self) private var model
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .medium))
                .symbolEffect(.rotate, isActive: model.syncing)
                .foregroundStyle(model.config != nil && model.report.state.needsAttention ? Color.accent : .ink)
                .frame(width: 48, height: 48)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(model.config == nil ? "Sync, not set up" : "Sync, \(model.report.message)")
    }
    private var symbol: String {
        if model.config == nil { return "icloud.slash" }
        switch model.report.state {
        case .ok: return model.syncing ? "arrow.triangle.2.circlepath" : "checkmark.icloud"
        case .never, .pending: return "arrow.triangle.2.circlepath"
        case .offline: return "icloud.slash"
        case .attention, .setup, .held, .error: return "exclamationmark.icloud"
        }
    }
}
extension SyncReport.State {
    var needsAttention: Bool { [.attention, .setup, .held, .error].contains(self) }
}
