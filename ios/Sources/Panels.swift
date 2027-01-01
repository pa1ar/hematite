import SwiftUI

/// Takes the bar's place above the keyboard.
struct EditorToolbar: View {
    @Environment(AppModel.self) private var model
    @Environment(Stage.self) private var stage
    let document: Document

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 0) {
                    key("Commands", "command") { stage.open(.commands) }
                    key("Link to a note", "link") { document.editor?.beginLink() }
                    key("Undo", "arrow.uturn.backward") { document.editor?.undoManager?.undo() }
                    key("Redo", "arrow.uturn.forward") { document.editor?.undoManager?.redo() }
                    key("Format", "textformat", on: document.panel == 0) { toggle(0) }
                    key("Insert", "text.badge.plus", on: document.panel == 1) { toggle(1) }
                }
                .padding(.horizontal, 4)
                .glassEffect(.regular.interactive(), in: .capsule)
                GlyphButton("Done", "xmark", size: 48) { Task { await document.finish() } }.glassEffect(.regular.interactive(), in: .circle)
            }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
    }
    private func toggle(_ page: Int) { document.panel = document.panel == page ? nil : page }
    private func key(_ label: String, _ symbol: String, on: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Glyph(symbol, size: 48, width: nil).frame(maxWidth: .infinity)
                .background { if on { Capsule().fill(Color.ink.opacity(0.14)).padding(.vertical, 4) } }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Formatting on one page, inserting and moving on the next. They stand where the keyboard was.
struct EditorPanels: View {
    @Bindable var document: Document
    /// Runs a command by its name in the shared list.
    let run: (String) -> Void
    let back: () -> Void
    let enter: () -> Void

    var body: some View {
        TabView(selection: Binding { document.panel ?? 0 } set: { if document.panel != nil { document.panel = $0 } }) {
            format.tag(0)
            insert.tag(1)
        }
        .tabViewStyle(.page(indexDisplayMode: .always))
        .dynamicTypeSize(...DynamicTypeSize.xLarge) // the keys keep the keyboard's size
        .foregroundStyle(.ink)
    }

    private var format: some View {
        VStack(spacing: 10) {
            HStack(spacing: 0) {
                ForEach(1...5, id: \.self) { n in level("H\(n)", n, size: 25 - CGFloat(n) * 2.2) }
                level("Body", 0, size: 16)
            }
            HStack {
                group([("format.bold", "bold", "Bold"), ("format.italic", "italic", "Italic"), ("format.strike", "strikethrough", "Strikethrough"), ("format.code", "chevron.left.forwardslash.chevron.right", "Inline code")])
                Spacer()
                group([("format.highlight", "highlighter", "Highlight"), ("insert.quote", "text.quote", "Quote")])
            }
            HStack {
                group([("list.bullet", "list.bullet", "Bullets"), ("list.number", "list.number", "Numbers"), ("list.task", "checklist", "Task")])
                Spacer()
                group([("list.outdent", "decrease.indent", "Outdent"), ("list.indent", "increase.indent", "Indent")])
                delete
            }
            HStack {
                group([("link", "link", "Link to a note"), ("link.web", "arrow.up.right.square", "Web link")])
                Spacer()
                group([("insert.footnote", "textformat.superscript", "Footnote"), ("insert.rule", "minus", "Divider")])
                Spacer()
                `return`
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.top, 16)
    }
    private var insert: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                VStack(spacing: 10) {
                    group([("line.up", "arrow.up.to.line", "Move line up"), ("line.down", "arrow.down.to.line", "Move line down")], width: 47)
                    group([("list.outdent", "arrow.left.to.line", "Outdent"), ("list.indent", "arrow.right.to.line", "Indent")], width: 47)
                    group([("line.delete", "trash", "Delete line"), ("line.select", "character.cursor.ibeam", "Select line")], width: 47)
                }
                Spacer(minLength: 0)
                VStack(spacing: 10) {
                    group([("template", "doc.on.doc", "Template"), ("insert.table", "tablecells", "Table")], width: 47)
                    group([("insert.code", "curlybraces", "Code block"), ("insert.callout", "exclamationmark.bubble", "Callout")], width: 47)
                    group([("insert.date", "calendar", "Date"), ("insert.time", "clock", "Time")], width: 47)
                }
                Spacer(minLength: 0)
                pad
            }
            HStack {
                group([("list.bullet", "list.bullet", "Bullets"), ("list.number", "list.number", "Numbers"), ("list.task", "checklist", "Task")])
                Spacer()
                delete
                `return`
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.top, 16)
    }
    private var pad: some View {
        ZStack {
            Circle().fill(Color.ink.opacity(0.13))
            arrow("Up", "chevron.up", .up).offset(y: -46)
            arrow("Down", "chevron.down", .down).offset(y: 46)
            arrow("Left", "chevron.left", .left).offset(x: -46)
            arrow("Right", "chevron.right", .right).offset(x: 46)
        }
        .frame(width: 146, height: 146)
    }
    private func arrow(_ name: String, _ symbol: String, _ way: UITextLayoutDirection) -> some View {
        Button { document.editor?.step(way) } label: { Glyph(symbol, size: 48) }
            .buttonRepeatBehavior(.enabled)
            .buttonStyle(Key())
            .accessibilityLabel("Cursor \(name.lowercased())")
    }
    private func level(_ text: String, _ n: Int, size: CGFloat) -> some View {
        let on = document.level == n
        return Button { run("heading.\(n)") } label: {
            Text(text).font(.system(size: size, weight: n == 0 ? .regular : .bold))
                .foregroundStyle(on ? Color.ground : .ink)
                .frame(maxWidth: .infinity, minHeight: Metrics.target)
                .background(on ? Color.muted : .clear, in: .capsule)
                .contentShape(.rect)
        }
        .buttonStyle(Key())
        .accessibilityLabel(n == 0 ? "Body text" : "Heading \(n)")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
    private func group(_ keys: [(id: String, symbol: String, name: String)], width: CGFloat = 52) -> some View {
        HStack(spacing: 1) {
            ForEach(keys, id: \.id) { key in
                Button { run(key.id) } label: { Glyph(key.symbol, size: Metrics.target, width: width).background(Color.ink.opacity(0.13)) }
                    .buttonStyle(Key())
                    .accessibilityLabel(key.name)
            }
        }
        .clipShape(.capsule)
    }
    private var delete: some View {
        Button(action: back) { Glyph("delete.left", size: Metrics.target).background(Color.ink.opacity(0.13), in: .circle) }
            .buttonRepeatBehavior(.enabled)
            .buttonStyle(Key())
            .accessibilityLabel("Delete")
    }
    private var `return`: some View {
        Button(action: enter) { Glyph("return.left", size: Metrics.target, width: 88).background(Color.ink.opacity(0.13), in: .capsule) }
            .buttonStyle(Key())
            .accessibilityLabel("Return")
    }
    private struct Key: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label.opacity(configuration.isPressed ? 0.5 : 1).sensoryFeedback(.selection, trigger: configuration.isPressed) { _, now in now }
        }
    }
}

/// One weight for every icon that floats over a page.
struct Glyph: View {
    let symbol: String
    let size: CGFloat
    let width: CGFloat?
    init(_ symbol: String, size: CGFloat = Metrics.target, width: CGFloat? = 0) { (self.symbol, self.size, self.width) = (symbol, size, width == 0 ? size : width) }
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size > Metrics.target ? 20 : 18, weight: .medium))
            .foregroundStyle(.ink)
            .frame(width: width, height: size)
            .contentShape(.rect)
    }
}
struct GlyphButton: View {
    let label: String, symbol: String, size: CGFloat, action: () -> Void
    init(_ label: String, _ symbol: String, size: CGFloat = Metrics.target, action: @escaping () -> Void) { (self.label, self.symbol, self.size, self.action) = (label, symbol, size, action) }
    var body: some View {
        Button(action: action) { Glyph(symbol, size: size) }.buttonStyle(.plain).accessibilityLabel(label)
    }
}
/// A page with one sidebar, filled while that sidebar is open.
struct SidebarGlyph: View {
    let right: Bool
    let open: Bool
    var body: some View {
        RoundedRectangle(cornerRadius: 5.5).strokeBorder(.ink, lineWidth: 1.8)
            .overlay(alignment: right ? .trailing : .leading) {
                RoundedRectangle(cornerRadius: open ? 2 : 1).fill(.ink).frame(width: open ? 7 : 1.8).padding(open ? 4 : 4.5)
            }
            .frame(width: 23, height: 21)
            .frame(width: Metrics.target, height: Metrics.target)
            .contentShape(.rect)
    }
}
