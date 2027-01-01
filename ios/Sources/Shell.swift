import SwiftUI

/// One page with a sidebar on each side, laid out like Obsidian 1.16 on iPhone.
struct Shell: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var drag: CGFloat?
    @State private var chrome = true
    @State private var stage = Stage()
    @State private var name = ""
    private var workspace: Workspace { model.workspace }

    private var layout: some View {
        GeometryReader { space in
            let width = max(min(space.size.width * 0.84, 360), 1)
            let rest: CGFloat = workspace.side == .left ? width : workspace.side == .right ? -width : 0
            let x = drag ?? rest
            let open = min(abs(x) / width, 1)
            ZStack(alignment: .leading) {
                Color.ground.ignoresSafeArea()
                if x > 0 || workspace.shown == .left {
                    LeftSidebar(actions: actions)
                        .frame(width: width)
                        .offset(x: (x - width) * 0.2)
                        .opacity(open)
                        .accessibilityHidden(x == 0)
                }
                if x < 0 || workspace.shown == .right {
                    RightSidebar()
                        .frame(width: width)
                        .offset(x: space.size.width - width + (x + width) * 0.2)
                        .opacity(open)
                        .accessibilityHidden(x == 0)
                }
                page(space, open: open).offset(x: x)
            }
            .safeAreaPadding(.top, space.safeAreaInsets.top > 0 ? 0 : 8) // landscape has no status bar above the buttons
            .gesture(SidePan(isEnabled: !(workspace.document?.editing ?? false), closed: workspace.side == .none, bar: space.size.height + space.safeAreaInsets.top - Metrics.bar) { phase in
                switch phase {
                case .moved(let by): workspace.pulled(rest + by); drag = min(max(rest + by, -width), width)
                case .ended(let by, let speed): settle(rest + by, speed: speed, from: workspace.side, width: width)
                }
            })
        }
    }
    private var covered: some View {
        layout
        .id(model.prefs.theme)
        .overlay {
            if let pane = stage.pane { CommandPane(pane: pane).transition(.opacity.combined(with: .offset(y: still ? 0 : -28))) }
        }
        .tint(.accent)
        .sheet(item: $stage.sheet) { content($0).environment(stage).tint(.accent) }
        .fullScreenCover(isPresented: $stage.presenting) { if let document = workspace.document { Presentation(document: document).tint(.accent) } }
    }
    var body: some View {
        covered
        .alert("Rename", isPresented: shown(\.naming), presenting: stage.naming) { path in
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Rename") {
                let folder = Notebook.folder(path), new = name.trimmingCharacters(in: .whitespaces)
                Task { await model.move(path, to: (folder.isEmpty ? "" : folder + "/") + new + ".md") }
            }
            .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .alert("New folder", isPresented: shown(\.folderIn), presenting: stage.folderIn) { parent in
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Create") { let new = name; Task { await model.createFolder(new, in: parent) } }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .onChange(of: stage.naming) { _, path in if let path { name = Notebook.title(path) } }
        .onChange(of: stage.folderIn) { _, parent in if parent != nil { name = "" } }
        .alert("Hematite", isPresented: Binding { model.problem != nil && stage.sheet == nil } set: { if !$0 { model.problem = nil } }) {
        } message: { Text(model.problem ?? "") }
        .confirmationDialog("Delete “\(Notebook.title(stage.doomed ?? ""))”?", isPresented: shown(\.doomed), titleVisibility: .visible, presenting: stage.doomed) { path in
            Button("Delete", role: .destructive) { Task { await model.delete(path) } }
        } message: { _ in if model.config != nil { Text("It is also deleted on your other devices.") } }
        .environment(stage)
    }
    private func shown(_ key: ReferenceWritableKeyPath<Stage, String?>) -> Binding<Bool> {
        Binding { stage[keyPath: key] != nil } set: { if !$0 { stage[keyPath: key] = nil } }
    }

    private var actions: NoteActions {
        NoteActions { stage.naming = $0 } move: { stage.sheet = .move($0) } delete: { stage.doomed = $0 }
    }
    @ViewBuilder private func content(_ sheet: Stage.Sheet) -> some View {
        switch sheet {
        case .settings: SettingsView { path in stage.sheet = nil; Task { await workspace.open(path) } }
        case .vaults: VaultsView()
        case .switcher:
            QuickSwitcher(prompt: "Find or create a note") { path in Task { await workspace.open(path) } } create: { name in Task { await model.create(name) } }
        case .merge(let path):
            QuickSwitcher(prompt: "Add “\(Notebook.title(path))” to", makes: false) { other in Task { await model.merge(path, into: other) } } create: { _ in }
        case .tabs: TabSwitcher()
        case .move(let path): FolderPicker(path: path)
        }
    }

    private func settle(_ x: CGFloat, speed: CGFloat, from side: Workspace.Side, width: CGFloat) {
        // Where the finger was heading, as far as a flick would carry it.
        let ahead = x + speed * 0.15
        let next: Workspace.Side = switch side {
        case .none: ahead > width / 2 ? .left : ahead < -width / 2 ? .right : .none
        case .left: ahead < width / 2 ? .none : .left
        case .right: ahead > -width / 2 ? .none : .right
        }
        let goal = next == .left ? width : next == .right ? -width : 0
        let way = goal - min(max(x, -width), width)
        workspace.slide(next, with: still ? nil : .interpolatingSpring(duration: 0.32, bounce: 0, initialVelocity: abs(way) > 1 ? min(max(speed / way, -20), 20) : 0)) { drag = nil }
    }
    private func slide(to side: Workspace.Side) {
        workspace.slide(workspace.side == side ? .none : side)
    }

    private func page(_ space: GeometryProxy, open: CGFloat) -> some View {
        let editing = workspace.document?.editing ?? false
        return NoteView(chrome: $chrome)
            .overlay(alignment: .top) {
                LinearGradient(colors: [.paper, .paper.opacity(0)], startPoint: .init(x: 0.5, y: 0.35), endPoint: .bottom)
                    .frame(height: space.safeAreaInsets.top + Metrics.header)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }
            .overlay {
                if workspace.side != .none {
                    Color.clear.contentShape(.rect).ignoresSafeArea().onTapGesture { slide(to: .none) }.accessibilityHidden(true)
                }
            }
            .overlay(alignment: .top) { if chrome || open > 0 { header.transition(.opacity) } }
            .overlay(alignment: .top) { PullHint().padding(.top, 2) }
            .overlay { if editing, stage.pane == nil, let document = workspace.document { InlineMenu(document: document) } }
            .overlay(alignment: .bottom) {
                if editing, let document = workspace.document {
                    if stage.pane != nil {} else if document.fields.field != nil || document.fields.wanted != nil { PropertyToolbar(document: document) } else { EditorToolbar(document: document) }
                } else if stage.pane == nil, chrome || open > 0 {
                    bar.transition(.opacity).allowsHitTesting(workspace.side == .none) // beside a sidebar the page is only the way back
                }
            }
            .animation(still ? nil : .easeOut(duration: 0.2), value: chrome)
            .ignoresSafeArea(editing ? [] : .keyboard) // a dialog's keyboard leaves the page alone
            .background { Color.paper.ignoresSafeArea() }
            .overlay { Color.rule.opacity(0.55 * open).ignoresSafeArea().allowsHitTesting(false) }
            .mask { RoundedRectangle(cornerRadius: open > 0 ? 44 : 0, style: .continuous).ignoresSafeArea() }
            .frame(width: space.size.width)
    }

    private var header: some View {
        GlassEffectContainer(spacing: 12) {
            HStack {
                Button { toggleSide(.left) } label: { SidebarGlyph(right: false, open: workspace.side == .left) }.buttonStyle(.plain).accessibilityLabel("Left sidebar")
                    .glassEffect(.regular.interactive(), in: .circle)
                Spacer()
                HStack(spacing: 0) {
                    if let document = workspace.document, !document.missing { MoreMenu(document: document, actions: actions) }
                    Button { toggleSide(.right) } label: { SidebarGlyph(right: true, open: workspace.side == .right) }.buttonStyle(.plain).accessibilityLabel(attention ? "Right sidebar, sync needs a look" : "Right sidebar")
                        .overlay(alignment: .topTrailing) {
                            if attention { Circle().fill(.tint).frame(width: 8, height: 8).padding(8) }
                        }
                }
                .padding(.horizontal, workspace.document == nil ? 0 : 5)
                .glassEffect(.regular.interactive(), in: .capsule)
            }
        }
        .padding(.horizontal, Metrics.margin)
    }
    private var attention: Bool { model.config != nil && model.report.state.needsAttention }
    private func toggleSide(_ side: Workspace.Side) {
        Task { if await workspace.leave() { slide(to: side) } }
    }

    private var bar: some View {
        GlassEffectContainer(spacing: 12) {
            HStack {
                HStack(spacing: 0) {
                    GlyphButton("Tabs, \(workspace.tabs.count) open", "square.on.square", size: Metrics.thumb) { stage.sheet = .tabs }
                        .contextMenu {
                            Button("New tab", systemImage: "plus") { Task { await workspace.newTab() } }
                            Button("Close tab", systemImage: "xmark") { Task { await workspace.close(workspace.current) } }
                            Button("Close all tabs", systemImage: "xmark.square", role: .destructive) { Task { await workspace.closeAll() } }
                        }
                    GlyphButton("Find a note", "magnifyingglass", size: Metrics.thumb) { stage.sheet = .switcher }
                    if !workspace.tab.back.isEmpty { GlyphButton("Back", "chevron.left", size: Metrics.thumb) { Task { await workspace.back() } } }
                    if !workspace.tab.forward.isEmpty { GlyphButton("Forward", "chevron.right", size: Metrics.thumb) { Task { await workspace.forward() } } }
                }
                .padding(.horizontal, 6)
                .glassEffect(.regular.interactive(), in: .capsule)
                Spacer()
                Button { Task { await model.createUntitled() } } label: {
                    Image(systemName: "plus").font(.system(size: 24, weight: .medium)).foregroundStyle(.onFill).frame(width: 56, height: 56)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.tint(.fill).interactive(), in: .circle)
                .accessibilityLabel("New note")
            }
        }
        .padding(.horizontal, 20)
        .contentShape(.rect)
        // A swipe along the bar goes to the next tab.
        .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { g in
            guard abs(g.translation.width) > 50, abs(g.translation.width) > 2 * abs(g.translation.height) else { return }
            Task { await workspace.step(g.translation.width < 0 ? 1 : -1) }
        })
    }
}

/// What can be done with a note, wherever it is listed.
struct NoteActions {
    let rename, move, delete: (String) -> Void

    @ViewBuilder @MainActor func buttons(_ path: String) -> some View {
        Button("Rename…", systemImage: "pencil") { rename(path) }
        Button("Move to…", systemImage: "folder") { move(path) }
        Button("Delete", systemImage: "trash", role: .destructive) { delete(path) }
    }
}

private struct MoreMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(Stage.self) private var stage
    let document: Document
    let actions: NoteActions

    var body: some View {
        let marked = model.workspace.bookmarks.contains(document.path)
        Menu {
            ControlGroup {
                if document.editing { item("read", "Read", "book") } else { item("read", "Edit", "pencil.line") }
                item("property", "Property", "plus.circle")
                ShareLink(item: document.draft, subject: Text(Notebook.title(document.path))) { Label("Share", systemImage: "square.and.arrow.up") }
            }
            Section { actions.buttons(document.path) }
            Section {
                item("copy", "Copy as Markdown", "doc.on.doc")
                Toggle("Source", systemImage: "chevron.left.forwardslash.chevron.right", isOn: Binding { model.prefs.source } set: { _ in model.run("source", from: stage) })
                item("search", "Find in note", "doc.text.magnifyingglass")
            }
            Section {
                item("bookmark", marked ? "Remove bookmark" : "Bookmark", marked ? "bookmark.slash" : "bookmark")
                item("present", "Start presentation", "play.rectangle")
                item("merge", "Merge note with…", "arrow.triangle.merge")
            }
        } label: { Glyph("ellipsis") }
            .menuOrder(.fixed)
            .tint(.ink)
            .accessibilityLabel("More options")
    }
    private func item(_ id: String, _ title: String, _ symbol: String) -> some View {
        Button(title, systemImage: symbol) { model.run(id, from: stage) }
    }
}

/// Follows a horizontal drag anywhere on the page, and leaves vertical ones to the text.
private struct SidePan: UIGestureRecognizerRepresentable {
    enum Phase { case moved(CGFloat), ended(CGFloat, CGFloat) }
    let isEnabled: Bool
    let closed: Bool
    let bar: CGFloat
    let action: (Phase) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }
    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }
    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) {
        pan.isEnabled = isEnabled
        context.coordinator.closed = closed
        context.coordinator.bar = bar
    }
    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let by = pan.translation(in: pan.view).x
        switch pan.state {
        case .changed: action(.moved(by))
        case .ended, .cancelled, .failed: action(.ended(by, pan.velocity(in: pan.view).x))
        default: break
        }
    }
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var closed = true
        var bar: CGFloat = 0
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let pan = g as? UIPanGestureRecognizer, let view = pan.view else { return false }
            let v = pan.velocity(in: view)
            guard abs(v.x) > abs(v.y) * 1.3 else { return false }
            guard closed else { return true }
            let at = pan.location(in: nil)
            if at.y > bar { return false } // the bar switches tabs
            // A wide code block scrolls first.
            var hit = view.hitTest(pan.location(in: view), with: nil)
            while let here = hit {
                if let scroll = here as? UIScrollView, scroll.contentSize.width > scroll.bounds.width + 1 { return false }
                hit = here.superview
            }
            return true
        }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer && other.view is UIScrollView
        }
    }
}
