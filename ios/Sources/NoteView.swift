import SwiftUI

/// The page: one note to read and write, or nothing yet.
struct NoteView: View {
    @Environment(AppModel.self) private var model
    @Environment(Stage.self) private var stage
    @Binding var chrome: Bool

    @State private var wanted: String?
    @State private var turn: CGFloat = 0
    @State private var dragging = false
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.openURL) private var openURL

    var body: some View {
        ZStack { // never an empty Group, which would drop the buttons around it
            if let document = model.workspace.document {
                if document.missing {
                    ContentUnavailableView("This note is gone", systemImage: "doc.questionmark", description: Text("It was deleted or renamed on another device."))
                } else if document.loaded {
                    // VoiceOver reads headings, links and tasks one by one until the note is edited.
                    if voiceOver, !document.editing { reader(document).id(ObjectIdentifier(document)) } else { page(document) }
                }
            } else if model.loaded { empty }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: Key(document: model.workspace.document.map(ObjectIdentifier.init), revision: model.revision)) { await model.workspace.document?.load() }
        .onChange(of: model.workspace.document.map(ObjectIdentifier.init)) { chrome = true }
        .onChange(of: model.workspace.document?.editing) { chrome = true }
        .confirmationDialog("No note named “\(wanted ?? "")”", isPresented: Binding { wanted != nil } set: { if !$0 { wanted = nil } }, titleVisibility: .visible, presenting: wanted) { name in
            Button("Create it") { Task { await model.create(name) } }
        }
    }
    private func page(_ document: Document) -> some View {
        SourceEditor(document: document) { name in
            let folder = Notebook.folder(document.path)
            return await model.move(document.path, to: (folder.isEmpty ? "" : folder + "/") + name + ".md")
        } open: { url in
            if follow(url, in: document) == .web { openURL(url) }
        } scrolled: { y, held in
            if held || y <= 8 { hide(at: y) } else { turn = y } // only the finger decides
        }
        .id(Mode(document: ObjectIdentifier(document), source: model.prefs.source))
        .ignoresSafeArea(.container, edges: .vertical)
    }
    private enum Followed { case note, web, refused }
    private func follow(_ url: URL, in document: Document) -> Followed {
        let rest = { (scheme: String) in String(url.absoluteString.dropFirst(scheme.count + 1)).removingPercentEncoding ?? "" }
        if url.scheme == MarkdownBlock.tagScheme { Task { await model.workspace.search("#" + rest(MarkdownBlock.tagScheme)) } }
        else if url.scheme == MarkdownBlock.scheme { Task { wanted = await document.follow(rest(MarkdownBlock.scheme)) } }
        else { return ["http", "https", "mailto"].contains(url.scheme?.lowercased()) ? .web : .refused }
        return .note
    }
    private struct Mode: Hashable {
        let document: ObjectIdentifier
        let source: Bool
    }
    private struct Key: Equatable {
        let document: ObjectIdentifier?
        let revision: Int
    }

    private var empty: some View {
        ScrollView { emptyText.containerRelativeFrame([.horizontal, .vertical]) }.pullsCommands()
    }
    private var emptyText: some View {
        VStack(spacing: 8) {
            if model.syncing, model.rows.isEmpty { ProgressView("Fetching notes") }
            else {
                Text("No note is open").font(.headline).foregroundStyle(.ink).padding(.bottom, 8)
                if model.config != nil, model.report.state != .ok { Text(model.report.message).font(.subheadline).foregroundStyle(.muted).multilineTextAlignment(.center) }
                Group {
                    Button("Create new note") { Task { await model.createUntitled() } }
                    Button("Go to note") { stage.sheet = .switcher }.disabled(model.rows.isEmpty)
                    if model.workspace.tabs.count > 1 { Button("Close tab") { Task { await model.workspace.close(model.workspace.current) } } }
                }
                .frame(minHeight: Metrics.target)
                .foregroundStyle(.tint)
            }
        }
        .padding(40)
    }

    private func reader(_ document: Document) -> some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if document.showsTitle {
                        Text(Notebook.title(document.path)).font(.noteTitle).foregroundStyle(.heading)
                            .accessibilityAddTraits(.isHeader)
                            .onTapGesture { document.begin(.title) }
                    }
                    PropertiesCard(document: document)
                    MarkdownView(blocks: document.blocks, toggle: document.toggle) { document.begin(.line($0)) }
                    // The rest of the page takes a tap too, so writing starts at the end.
                    Color.clear.frame(height: 240).contentShape(.rect).onTapGesture { document.begin(.end) }
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, Metrics.margin + 4)
                .padding(.top, 8)
                .frame(maxWidth: 700, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .contentMargins(.top, Metrics.header, for: .scrollContent)
            .contentMargins(.top, Metrics.header, for: .scrollIndicators)
            .pullsCommands()
            .onScrollPhaseChange { _, phase in dragging = phase == .interacting }
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, y in
                // Only the finger decides. A bounce or rows being measured also move the page.
                if dragging || y <= 8 { hide(at: y) } else { turn = y }
            }
            .onChange(of: document.target, initial: true) { _, line in
                guard let line else { return }
                document.target = nil
                withAnimation { scroll.scrollTo(line, anchor: .init(x: 0, y: 0.1)) }
            }
        }
        .environment(\.openURL, OpenURLAction { url in
            switch follow(url, in: document) { case .note: .handled; case .web: .systemAction; case .refused: .discarded }
        })
    }
    /// The buttons step aside while reading down and return on the way up.
    private func hide(at y: CGFloat) {
        if y <= 8 || voiceOver { chrome = true; turn = y }
        else if chrome { if y < turn { turn = y } else if y - turn > 32 { chrome = false; turn = y } }
        else if y > turn { turn = y } else if turn - y > 24 { chrome = true; turn = y }
    }
}

/// Pulling the page past its top opens the commands.
private struct PullsCommands: ViewModifier {
    @Environment(Stage.self) private var stage
    @State private var held = false
    func body(content: Content) -> some View {
        content
            .scrollBounceBehavior(.always)
            .onScrollPhaseChange { _, phase in
                if held, phase != .interacting { stage.release() }
                held = phase == .interacting
            }
            .onScrollGeometryChange(for: CGFloat.self) { max(0, -($0.contentOffset.y + $0.contentInsets.top)) } action: { _, y in if held { stage.pull = y } }
            .accessibilityAction(named: "Commands") { stage.open(.commands) }
    }
}
private extension View {
    func pullsCommands() -> some View { modifier(PullsCommands()) }
}

/// The note as slides, cut at its dividers.
struct Presentation: View {
    @Environment(\.dismiss) private var dismiss
    let document: Document
    var body: some View {
        TabView {
            ForEach(Array(slides.enumerated()), id: \.offset) { _, blocks in
                ScrollView { MarkdownView(blocks: blocks, toggle: { _ in }).padding(28).frame(maxWidth: 800).frame(maxWidth: .infinity) }
                    .defaultScrollAnchor(.center, for: .alignment)
            }
        }
        .tabViewStyle(.page)
        .indexViewStyle(.page(backgroundDisplayMode: .always))
        .dynamicTypeSize(.xxxLarge)
        .background { Color.paper.ignoresSafeArea() }
        .overlay(alignment: .topTrailing) { GlyphButton("End presentation", "xmark") { dismiss() }.glassEffect(.regular.interactive(), in: .circle).padding(.trailing, Metrics.margin) }
        .statusBarHidden()
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }
    private var slides: [[MarkdownBlock]] {
        let parts = document.blocks.split { $0.kind == .rule }.map(Array.init)
        guard document.showsTitle else { return parts }
        return [[MarkdownBlock(id: -1, kind: .heading(1), text: Notebook.title(document.path))] + (parts.first ?? [])] + parts.dropFirst()
    }
}
