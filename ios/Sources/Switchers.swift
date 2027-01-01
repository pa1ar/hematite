import SwiftUI

/// Every open tab as a small page, two in a row.
struct TabSwitcher: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let workspace = model.workspace
        ScrollViewReader { scroll in
            ScrollView {
                LazyVGrid(columns: [.init(.flexible(), spacing: 16), .init(.flexible())], spacing: 20) {
                    ForEach(workspace.tabs) { tab in
                        TabCard(tab: tab, current: tab.id == workspace.current) {
                            Task { await workspace.select(tab.id); dismiss() }
                        } close: {
                            Task { await workspace.close(tab.id) }
                        }
                        .id(tab.id)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 24)
            }
            .contentMargins(.bottom, Metrics.bar, for: .scrollContent)
            .onAppear { scroll.scrollTo(workspace.current) }
        }
        .overlay(alignment: .bottom) {
            GlassEffectContainer(spacing: 12) {
                HStack {
                    Button { dismiss() } label: {
                        Image(systemName: "checkmark").font(.system(size: 22, weight: .medium)).foregroundStyle(.onFill).frame(width: Metrics.thumb, height: Metrics.thumb)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.tint(.fill).interactive(), in: .circle)
                    .accessibilityLabel("Done")
                    Spacer()
                    Menu {
                        Button("Close all tabs", systemImage: "xmark.square", role: .destructive) { Task { await workspace.closeAll(); dismiss() } }
                        Button("Close other tabs", systemImage: "xmark") { Task { await workspace.closeAll(except: workspace.current) } }.disabled(workspace.tabs.count < 2)
                    } label: {
                        Text(workspace.tabs.count == 1 ? "1 tab" : "\(workspace.tabs.count) tabs").foregroundStyle(.ink).monospacedDigit()
                            .padding(.horizontal, 20).frame(height: 48).contentShape(.capsule)
                    }
                    .glassEffect(.regular.interactive(), in: .capsule)
                    Spacer()
                    Button { Task { await workspace.newTab(); dismiss() } } label: {
                        Image(systemName: "plus").font(.system(size: 20, weight: .medium)).foregroundStyle(.ink).frame(width: Metrics.thumb, height: Metrics.thumb).contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .accessibilityLabel("New tab")
                }
            }
            .padding(.horizontal, 24)
        }
        .background { Color.ground.ignoresSafeArea() }
        .presentationDragIndicator(.visible)
    }
}

private struct TabCard: View {
    @Environment(AppModel.self) private var model
    let tab: NoteTab
    let current: Bool
    let open: () -> Void
    let close: () -> Void
    @State private var blocks: [MarkdownBlock] = []
    private static let scale: CGFloat = 0.46

    private var name: String { tab.path.map(Notebook.title) ?? "New tab" }

    var body: some View {
        VStack(spacing: 8) {
            Button(action: open) {
                Color.paper
                    .frame(height: 200)
                    .overlay(alignment: .topLeading) {
                        GeometryReader { g in
                            VStack(alignment: .leading, spacing: 14) {
                                Text(name).font(.noteTitle).foregroundStyle(.heading).lineLimit(2).padding(.trailing, 52) // beside the close button
                                MarkdownView(blocks: blocks, toggle: { _ in })
                            }
                            .padding(.init(top: 30, leading: 28, bottom: 0, trailing: 28))
                            .frame(width: g.size.width / Self.scale, alignment: .topLeading)
                            .fixedSize(horizontal: false, vertical: true)
                            .scaleEffect(Self.scale, anchor: .topLeading)
                        }
                        .dynamicTypeSize(.large)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
                    .clipShape(.rect(cornerRadius: 22))
                    .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(current ? AnyShapeStyle(.tint) : AnyShapeStyle(.rule), lineWidth: current ? 2 : 1) }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(name)
            .accessibilityAddTraits(current ? .isSelected : [])
            .overlay(alignment: .topTrailing) {
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(.ink)
                        .frame(width: 28, height: 28).background(.rule, in: .circle)
                        .frame(width: Metrics.target, height: Metrics.target).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close \(name)")
            }
            Text(name).font(.subheadline).foregroundStyle(.ink).lineLimit(1).accessibilityHidden(true)
        }
        .task(id: tab.path) {
            guard let path = tab.path, let text = try? await model.notebook.read(path) else { blocks = []; return }
            let all = MarkdownBlock.parse(text)
            let repeats = all.first.map { $0.kind == .heading(1) && $0.text == name } ?? false
            blocks = Array(all.dropFirst(repeats ? 1 : 0).prefix(16))
        }
    }
}

/// Opens a note by a few letters of its name, or creates one.
struct QuickSwitcher: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let prompt: String
    /// Whether a name without a note makes one.
    var makes = true
    let pick: (String) -> Void
    let create: (String) -> Void
    @State private var query = ""
    @State private var hits: [Core.Row] = []
    @FocusState private var typing: Bool

    private var name: String { query.trimmingCharacters(in: .whitespaces) }
    private var isNew: Bool { makes && model.isNew(name) }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(hits) { NoteRow(row: $0, preview: false, open: choose) }
                if isNew {
                    Button { dismiss(); create(name) } label: {
                        Label("Create “\(name)”", systemImage: "plus")
                            .foregroundStyle(.tint)
                            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                            .padding(.horizontal, 20)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 20)
        }
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 10) {
                SearchField(prompt: prompt, text: $query, focus: $typing) {
                    if let first = hits.first { choose(first.path) } else if isNew { dismiss(); create(name) }
                }
                GlyphButton("Close", "xmark") { dismiss() }.glassEffect(.regular.interactive(), in: .circle)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(.ground)
        }
        .background { Color.ground.ignoresSafeArea() }
        .presentationDragIndicator(.visible)
        .onAppear { typing = true }
        .task(id: query) { hits = await model.notes(named: query) }
    }
    private func choose(_ path: String) { dismiss(); pick(path) }
}

/// Where a note should live. A name that is not there yet becomes a folder.
struct FolderPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let path: String
    @State private var query = ""
    @FocusState private var typing: Bool

    var body: some View {
        let name = query.trimmingCharacters(in: .whitespaces)
        let all = model.folders.union(FileTree.folders(model.rows.map(\.path))).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        let found = all.filter { $0 != Notebook.folder(path) && (name.isEmpty || $0.localizedCaseInsensitiveContains(name)) }
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Move “\(Notebook.title(path))” to").font(.headline).foregroundStyle(.ink).padding(.horizontal, 20).padding(.bottom, 8)
                if name.isEmpty, !Notebook.folder(path).isEmpty { row(model.name, "tray", to: "") }
                ForEach(found, id: \.self) { row($0, "folder", to: $0) }
                if !name.isEmpty, !all.contains(where: { $0.lowercased() == name.lowercased() }) { row("New folder “\(name)”", "folder.badge.plus", to: name) }
            }
            .padding(.top, 28)
        }
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 10) {
                SearchField(prompt: "Find or name a folder", text: $query, focus: $typing)
                GlyphButton("Close", "xmark") { dismiss() }.glassEffect(.regular.interactive(), in: .circle)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(.ground)
        }
        .background { Color.ground.ignoresSafeArea() }
        .presentationDragIndicator(.visible)
    }
    private func row(_ label: String, _ symbol: String, to folder: String) -> some View {
        Button {
            dismiss()
            Task { await model.move(path, to: (folder.isEmpty ? "" : folder + "/") + Notebook.title(path) + ".md") }
        } label: {
            Label(label, systemImage: symbol).foregroundStyle(.ink)
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .padding(.horizontal, 20)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

struct NoteRow: View {
    let row: Core.Row
    var preview = true
    let open: (String) -> Void
    var body: some View {
        Button { open(row.path) } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(Notebook.title(row.path)).foregroundStyle(.ink).lineLimit(1)
                if preview, row.preview != row.path { Text(row.preview).font(.footnote).foregroundStyle(.muted).lineLimit(2).multilineTextAlignment(.leading) }
                if !Notebook.folder(row.path).isEmpty { Text(Notebook.folder(row.path)).font(.caption).foregroundStyle(.muted).lineLimit(1) }
            }
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, preview ? 6 : 0)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

struct SearchField: View {
    let prompt: String
    @Binding var text: String
    let focus: FocusState<Bool>.Binding
    var glass = false
    var submit: () -> Void = {}
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.muted)
            TextField(prompt, text: $text, prompt: Text(prompt).foregroundStyle(.muted))
                .focused(focus)
                .foregroundStyle(.ink)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.go)
                .onSubmit(submit)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.muted).frame(width: 32, height: Metrics.target).contentShape(.rect) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear")
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, text.isEmpty ? 16 : 6)
        .frame(minHeight: glass ? 48 : Metrics.target)
        .background(glass ? Color.clear : .rule, in: .capsule)
        .glassEffect(glass ? .regular : .identity, in: .capsule)
    }
}
