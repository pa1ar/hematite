import SwiftUI

/// What fits at the cursor: commands after a slash, notes after [[, and names and values of properties.
struct InlineMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(Stage.self) private var stage
    let document: Document
    @State private var notes: [Core.Row] = []
    @ScaledMetric(relativeTo: .body) private var row: CGFloat = 44

    private struct Option: Identifiable {
        let id, title: String
        var detail = "", symbol = "", tail = ""
        let run: () -> Void
    }
    private struct Menu {
        /// A new one starts at its best hit.
        let id: String
        let caret: CGRect
        var options: [Option] = []
        /// Return takes the first one.
        var first = false
        var width: CGFloat?
    }
    private var link: String? { document.fields.field.map(\.link) ?? document.typed.flatMap { $0.kind == .link ? $0.query : nil } }

    private var menu: Menu? {
        if let field = document.fields.field {
            let text = field.text.trimmingCharacters(in: .whitespaces)
            let fits = { (s: String) in text.isEmpty || (s.localizedCaseInsensitiveContains(text) && s != text) }
            switch field.spot {
            case .value where field.link != nil: return .init(id: "[[" + field.link!, caret: field.caret, options: links(field.link!), first: true, width: 300)
            case .name(let old):
                let taken = Set(document.properties.map { $0.name.lowercased() }.filter { $0 != old?.lowercased() })
                let found = document.fields.known.filter { !taken.contains($0.name.lowercased()) && $0.name != old && fits($0.name) }
                return .init(id: text, caret: field.caret, options: found.map { one in Option(id: one.name, title: one.name, symbol: NoteProperty.symbol(one.name, one.kind)) { document.fields.choose(name: one.name) } }, width: 240)
            case .value(let name, _):
                let used = Set(document.fields.property(name)?.values ?? [])
                let found = document.fields.known.first { $0.name.lowercased() == name.lowercased() }?.values.filter { !used.contains($0) && fits($0) } ?? []
                return .init(id: text, caret: field.caret, options: found.prefix(100).map { value in
                    let link = NoteProperty.link(value)
                    return Option(id: value, title: link?.shown ?? value, tail: link == nil ? "" : "link") { document.fields.choose(value: value) }
                }, width: 260)
            }
        }
        guard let typed = document.typed else { return nil }
        if typed.kind == .link { return .init(id: "[[" + typed.query, caret: typed.caret, options: links(typed.query), first: true) }
        return .init(id: typed.query, caret: typed.caret, options: Command.match(model.slashCommands(stage), typed.query).map { c in Option(id: c.id, title: c.title, symbol: c.symbol) { choose(c) } }, first: true)
    }

    var body: some View {
        GeometryReader { space in
            if let menu, !menu.options.isEmpty, menu.caret != .zero {
                let frame = space.frame(in: .global)
                let top = menu.caret.minY - frame.minY, bottom = menu.caret.maxY - frame.minY
                let above = top - Metrics.header - 16, below = space.size.height - bottom - Metrics.bar
                let up = menu.width == nil ? above >= min(below, 3 * row) : below < 2.5 * row && above > below // a property keeps its row in sight above
                let all = menu.options.reduce(12) { $0 + ($1.detail.isEmpty ? row : row + 10) }
                let height = min(all, max(up ? above : below, 2 * row), 264)
                let width = min(menu.width ?? .infinity, space.size.width - 24)
                list(menu)
                    .frame(width: width, height: height)
                    .background(Color.ground.opacity(0.7), in: .rect(cornerRadius: 24)) // text runs right behind it
                    .glassEffect(.regular, in: .rect(cornerRadius: 24))
                    .clipShape(.rect(cornerRadius: 24))
                    .offset(x: menu.width == nil ? 12 : min(max(menu.caret.minX - frame.minX - 18, 12), space.size.width - width - 12), y: up ? top - height - 6 : bottom + 10)
                    .onAppear { arm(menu) }
                    .onChange(of: "\(menu.first)\(menu.id)\(menu.options.first?.id ?? "")") { arm(menu) }
                    .onDisappear { document.take = nil }
            }
        }
        .task(id: link) { if let link { notes = await model.notes(named: link) } else { notes = [] } }
    }
    private func list(_ menu: Menu) -> some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(menu.options) { option in
                    Button(action: option.run) {
                        HStack(spacing: 10) {
                            if !option.symbol.isEmpty { Image(systemName: option.symbol).foregroundStyle(.muted).frame(width: 24) }
                            VStack(alignment: .leading, spacing: 1) {
                                Text(option.title).lineLimit(1)
                                if !option.detail.isEmpty { Text(option.detail).font(.caption).foregroundStyle(.muted).lineLimit(1) }
                            }
                            Spacer(minLength: 0)
                            if !option.tail.isEmpty { Image(systemName: option.tail).font(.subheadline).foregroundStyle(.muted).accessibilityLabel("Link") }
                        }
                        .foregroundStyle(.ink)
                        .frame(maxWidth: .infinity, minHeight: option.detail.isEmpty ? row : row + 10, alignment: .leading)
                        .padding(.horizontal, 12)
                        .background(menu.first && option.id == menu.options.first?.id ? Color.ink.opacity(0.09) : .clear, in: .rect(cornerRadius: 18))
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(6)
        }
        .scrollIndicators(.hidden)
        .id(menu.id)
    }
    private func links(_ query: String) -> [Option] {
        let name = query.trimmingCharacters(in: .whitespaces)
        var all = notes.map { row in Option(id: row.path, title: Notebook.title(row.path), detail: Notebook.folder(row.path)) { link(to: row.path) } }
        if model.isNew(name) { all.append(Option(id: "+", title: "Link to new note “\(name)”", symbol: "plus") { finish(name) }) }
        return all
    }
    private func arm(_ menu: Menu) {
        document.take = !menu.first ? nil : link == nil ? menu.options.first?.run : {
            // The list may still show the letters before the last one.
            Task {
                guard let query = link else { return }
                if let best = await model.notes(named: query).first { link(to: best.path) } else { finish(query.trimmingCharacters(in: .whitespaces)) }
            }
        }
    }
    private func link(to path: String) { Task { if let name = try? await model.notebook.link(to: path, from: document.path) { finish(name) } } }
    private func finish(_ name: String) {
        if document.fields.field != nil { document.fields.choose(link: name) } else if let typed = document.typed { document.editor?.finishLink(name, over: typed.range) }
    }
    private func choose(_ command: Command) {
        guard let typed = document.typed else { return }
        document.editor?.erase(typed.range)
        Task { await command.run() }
    }
}

extension AppModel {
    /// Notes by a few letters of their name. Without any, the ones opened last come first.
    func notes(named query: String) async -> [Core.Row] {
        let name = query.trimmingCharacters(in: .whitespaces)
        guard name.isEmpty else { return (try? await notebook.rows(name, namesOnly: true)) ?? [] }
        let all = Dictionary(uniqueKeysWithValues: rows.map { ($0.path, $0) }), here = workspace.document?.path
        let recent = workspace.recents.filter { $0 != here }.compactMap { all[$0] }
        let known = Set(recent.map(\.path))
        return recent + rows.filter { !known.contains($0.path) && $0.path != here }
    }
    func isNew(_ name: String) -> Bool { !name.isEmpty && !rows.contains { Notebook.title($0.path).lowercased() == name.lowercased() || $0.path.lowercased() == name.lowercased() + ".md" } }
}
