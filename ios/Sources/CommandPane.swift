import SwiftUI

/// Everything the app can do, a pull away from any note.
struct CommandPane: View {
    @Environment(AppModel.self) private var model
    @Environment(Stage.self) private var stage
    @Environment(\.verticalSizeClass) private var height
    let pane: Stage.Pane
    @State private var query = ""
    @FocusState private var typing: Bool
    @ScaledMetric(relativeTo: .body) private var row: CGFloat = 46

    private var hits: [Command] {
        switch pane {
        case .commands: Command.match(query.isEmpty ? model.ordered(model.commands(stage)) : model.commands(stage), query)
        case .templates:
            Command.match(model.templates.map { path in Command(id: path, title: Notebook.title(path), symbol: "doc.on.doc", need: .text) { await model.insertTemplate(path) } }, query)
        }
    }

    var body: some View {
        let hits = hits
        ZStack(alignment: .bottom) {
            Color.ground.opacity(0.78).ignoresSafeArea().onTapGesture(perform: cancel).accessibilityHidden(true)
            GlassEffectContainer(spacing: 8) {
                VStack(spacing: 8) {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(hits) { row($0, first: $0.id == hits.first?.id) }
                            if hits.isEmpty { Text(nothing).font(.subheadline).foregroundStyle(.muted).multilineTextAlignment(.center).padding(24) }
                        }
                        .padding(8)
                    }
                    .scrollIndicators(.hidden)
                    .frame(maxHeight: hits.isEmpty ? 92 : CGFloat(hits.count) * row + 16) // a short list stays by the field
                    .glassEffect(.regular, in: .rect(cornerRadius: 28))
                    .clipShape(.rect(cornerRadius: 28))
                    HStack(spacing: 8) {
                        SearchField(prompt: pane == .commands ? "Select a command" : "Select a template", text: $query, focus: $typing, glass: true) { if let first = hits.first { run(first) } }
                        GlyphButton("Close", "xmark", size: 48, action: cancel).glassEffect(.regular.interactive(), in: .circle)
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, height == .compact ? 0 : Metrics.header + 8) // on its side a phone has no room to spare
            .padding(.bottom, 8)
        }
        .onAppear { typing = true }
        .onChange(of: pane) {
            query = ""
            Task { typing = true } // Return let go of the field
        }
        .accessibilityAction(.escape, cancel)
    }
    private var nothing: String {
        pane == .templates && model.templates.isEmpty ? "Notes in the folder “\(model.prefs.templateFolder)” are templates. There are none yet." : "Nothing matches"
    }
    private func run(_ command: Command) {
        if pane == .templates {
            stage.close()
            model.workspace.document?.editor?.becomeFirstResponder()
            Task { await command.run() }
        } else { model.run(command, from: stage) }
    }
    private func cancel() {
        stage.close()
        // The page takes the keyboard from the field, so it never leaves the screen.
        if let document = model.workspace.document, document.editing { document.editor?.becomeFirstResponder() } else { typing = false }
    }
    private func row(_ command: Command, first: Bool) -> some View {
        let pinned = model.prefs.pinned.contains(command.id)
        let pin = { model.prefs.pinned = pinned ? model.prefs.pinned.filter { $0 != command.id } : model.prefs.pinned + [command.id] }
        return HStack(spacing: 0) {
            Button { run(command) } label: {
                Text(command.title).foregroundStyle(.ink).frame(maxWidth: .infinity, minHeight: row, alignment: .leading).padding(.leading, 16).contentShape(.rect)
            }
            .buttonStyle(.plain)
            if pane == .commands, pinned || first {
                Button(action: pin) {
                    Image(systemName: pinned ? "pin.fill" : "pin").font(.footnote).foregroundStyle(.muted).frame(width: Metrics.target, height: Metrics.target).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(pinned ? "Unpin \(command.title)" : "Pin \(command.title)")
            }
        }
        .background(first ? Color.ink.opacity(0.09) : .clear, in: .rect(cornerRadius: 20))
        .contextMenu { if pane == .commands { Button(pinned ? "Unpin" : "Pin to the top", systemImage: pinned ? "pin.slash" : "pin", action: pin) } }
    }
}

/// Grows out of the top edge while the page is pulled.
struct PullHint: View {
    @Environment(Stage.self) private var stage
    var body: some View {
        let part = min(stage.pull / Stage.enough, 1)
        Image(systemName: "command")
            .font(.system(size: 18, weight: .medium))
            .foregroundStyle(part == 1 ? Color.onFill : .ink)
            .frame(width: 44, height: 44)
            .glassEffect(part == 1 ? .regular.tint(.fill) : .regular, in: .circle)
            .scaleEffect(0.5 + 0.5 * part)
            .opacity(part)
            .animation(.snappy(duration: 0.15), value: part == 1)
            .sensoryFeedback(.impact(weight: .medium), trigger: part == 1) { _, now in now }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
