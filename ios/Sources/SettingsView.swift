import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let open: (String) -> Void
    @State private var query = ""
    @FocusState private var typing: Bool

    enum Page: String, CaseIterable, Hashable {
        case sync = "Sync", appearance = "Appearance", editor = "Editor", files = "Files and links", daily = "Daily notes", templates = "Templates", commands = "Commands", vaults = "Vaults"
        var symbol: String {
            switch self { case .sync: "arrow.triangle.2.circlepath"; case .appearance: "paintpalette"; case .editor: "pencil.line"; case .files: "folder.badge.gearshape"; case .daily: "calendar"; case .templates: "doc.on.doc"; case .commands: "command"; case .vaults: "tray.2" }
        }
        /// What is inside, so a search finds it.
        var holds: String {
            switch self {
            case .sync: "server token connect disconnect conflict mac"
            case .appearance: "theme color blood graphite paper pine ocean dark light"
            case .editor: "markdown source marks live preview spelling"
            case .files: "new note location folder search field follow open note"
            case .daily: "journal calendar folder template"
            case .templates: "folder insert slash"
            case .commands: "pin palette pull down"
            case .vaults: "create delete switch"
            }
        }
    }

    var body: some View {
        let wanted = query.trimmingCharacters(in: .whitespaces).lowercased()
        NavigationStack {
            Form {
                Section {
                    ForEach(Page.allCases.filter { wanted.isEmpty || $0.rawValue.lowercased().contains(wanted) || $0.holds.contains(wanted) }, id: \.self) { page in
                        NavigationLink(value: page) {
                            HStack {
                                Label { Text(page.rawValue).foregroundStyle(.ink) } icon: { Image(systemName: page.symbol).foregroundStyle(.ink) }
                                Spacer()
                                if let note = note(page) { Text(note).font(.subheadline).foregroundStyle(.muted).lineLimit(1) }
                            }
                        }
                    }
                }
                .listRowBackground(Color.ground)
            }
            .scrollContentBackground(.hidden)
            .background(.paper)
            .safeAreaInset(edge: .bottom) { SearchField(prompt: "Search settings", text: $query, focus: $typing, glass: true).padding(.horizontal, 20).padding(.vertical, 8) }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close", systemImage: "xmark") { dismiss() } } }
            .navigationDestination(for: Page.self) { page in
                if page == .sync { SyncView(open: open) } else if page == .vaults { VaultList() } else {
                    Form { content(page).listRowBackground(Color.ground) }
                        .scrollContentBackground(.hidden)
                        .background(.paper)
                        .navigationTitle(page.rawValue)
                }
            }
        }
        .preferredColorScheme(Palette.named(model.prefs.theme).light ? .light : .dark)
    }
    private func note(_ page: Page) -> String? {
        switch page {
        case .sync: model.config == nil ? "Off" : model.report.message
        case .appearance: model.prefs.theme.capitalized
        case .vaults: model.name
        default: nil
        }
    }
    @ViewBuilder private func content(_ page: Page) -> some View {
        @Bindable var model = model
        let folders = model.folders.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        switch page {
        case .appearance:
            Section {
                ForEach(Palette.all, id: \.name) { p in
                    Button { model.prefs.theme = p.name } label: {
                        HStack(spacing: 14) {
                            HStack(spacing: 0) { Color(p.paper); Color(p.ink); Color(p.accent) }.frame(width: 60, height: 28).clipShape(.capsule).overlay { Capsule().strokeBorder(.rule) }
                            Text(p.name.capitalized).foregroundStyle(.ink)
                            Spacer()
                            if p.name == model.prefs.theme { Image(systemName: "checkmark").foregroundStyle(.accent) }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(p.name == model.prefs.theme ? .isSelected : [])
                }
            } footer: { Text("The same themes as on the Mac. Text size follows the iPhone’s setting.").foregroundStyle(.muted) }
        case .editor:
            Section {
                Toggle("Show Markdown source", isOn: $model.prefs.source)
                Toggle("Check spelling", isOn: $model.prefs.spelling)
            } footer: { Text("Without the source, marks such as ** and [[ ]] hide on every line except the one you write in.").foregroundStyle(.muted) }
            .tint(.fill)
        case .files:
            Section {
                Picker("New notes", selection: $model.prefs.newNotesBesideCurrent) { Text("Top of the vault").tag(false); Text("Beside the open note").tag(true) }
                Toggle("Search field above files", isOn: $model.prefs.showFilter)
                Toggle("Follow the open note in files", isOn: $model.prefs.autoReveal)
            }
            .tint(.fill)
        case .daily:
            Section {
                folder("Folder", $model.prefs.dailyFolder, folders, top: true)
                Picker("Template", selection: $model.prefs.dailyTemplate) { Text("None").tag(""); ForEach(model.templates, id: \.self) { Text(Notebook.title($0)).tag($0) } }.tint(.muted)
            } footer: { Text("Days are named like \(Days.day(.now)) and weeks like \(Days.week(.now)).").foregroundStyle(.muted) }
        case .templates:
            Section { folder("Folder", $model.prefs.templateFolder, folders, top: false) } footer: {
                Text("Every note in this folder is a template. Type / while writing to insert one. {{date}}, {{time}} and {{title}} are filled in.").foregroundStyle(.muted)
            }
        case .commands: PinnedCommands()
        default: EmptyView()
        }
    }
    private func folder(_ title: String, _ value: Binding<String>, _ all: [String], top: Bool) -> some View {
        Picker(title, selection: value) {
            if top { Text("Top of the vault").tag("") }
            ForEach(all, id: \.self) { Text($0).tag($0) }
            if !value.wrappedValue.isEmpty, !all.contains(value.wrappedValue) { Text("\(value.wrappedValue) (not there yet)").tag(value.wrappedValue) }
        }
        .tint(.muted)
    }
}

private struct PinnedCommands: View {
    @Environment(AppModel.self) private var model
    @Environment(Stage.self) private var stage
    var body: some View {
        let all = model.commands(stage)
        let pinned = model.prefs.pinned.compactMap { id in all.first { $0.id == id } }
        Section("Pinned to the top") {
            ForEach(pinned) { Text($0.title).foregroundStyle(.ink) }
                .onMove { from, to in var next = pinned.map(\.id); next.move(fromOffsets: from, toOffset: to); model.prefs.pinned = next }
                .onDelete { gone in var next = pinned.map(\.id); next.remove(atOffsets: gone); model.prefs.pinned = next }
            if pinned.isEmpty { Text("Nothing yet").foregroundStyle(.muted) }
        }
        Section("All commands") {
            ForEach(all.filter { !model.prefs.pinned.contains($0.id) }) { c in
                Button { model.prefs.pinned.append(c.id) } label: {
                    HStack { Text(c.title).foregroundStyle(.ink); Spacer(); Image(systemName: "pin").foregroundStyle(.muted) }.contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Pins it")
            }
        }
    }
}

struct VaultsView: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack { VaultList().toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close", systemImage: "xmark") { dismiss() } } } }
    }
}
private struct VaultList: View {
    @Environment(AppModel.self) private var model
    @Environment(Stage.self) private var stage
    @State private var name = ""
    @State private var doomed: String?

    var body: some View {
        let synced = model.link.map { $0.folder ?? $0.vault }
        Form {
            Section {
                ForEach(model.vaults, id: \.self) { vault in
                    Button { Task { await model.open(vault: vault); leave() } } label: {
                        HStack {
                            Text(vault).foregroundStyle(.ink)
                            Spacer()
                            if vault == synced { Image(systemName: "checkmark.icloud").foregroundStyle(.muted).accessibilityLabel("Syncs") }
                            if vault == model.name { Image(systemName: "checkmark").foregroundStyle(.accent).accessibilityLabel("Open") }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .swipeActions { if vault != model.name, vault != synced { Button("Delete", role: .destructive) { doomed = vault } } }
                }
            } footer: { Text("Each vault is a folder in the Files app, under Hematite. Swipe to delete one that is neither open nor synced.").foregroundStyle(.muted) }
            .listRowBackground(Color.ground)
            Section("New vault") {
                TextField("Name", text: $name, prompt: Text("Name").foregroundStyle(.muted))
                Button("Create and open") { let new = name; name = ""; Task { await model.create(vault: new); leave() } }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .listRowBackground(Color.ground)
            if let problem = model.problem { Section { Text(problem).foregroundStyle(.accent) }.listRowBackground(Color.ground) }
        }
        .scrollContentBackground(.hidden)
        .background(.paper)
        .navigationTitle("Vaults")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Delete the vault “\(doomed ?? "")” from this iPhone?", isPresented: Binding { doomed != nil } set: { if !$0 { doomed = nil } }, titleVisibility: .visible, presenting: doomed) { vault in
            Button("Delete", role: .destructive) { Task { await model.remove(vault: vault) } }
        }
    }
    private func leave() { if model.problem == nil { stage.sheet = nil } }
}
