import SwiftUI

struct SyncView: View {
    @Environment(AppModel.self) private var model
    let open: (String) -> Void
    @State private var endpoint = ""
    @State private var vault = ""
    @State private var token = ""
    @State private var problem: String?
    @State private var busy = false
    @State private var leaving = false

    var body: some View {
        Form {
            if let config = model.config { connected(config) } else { setup }
        }
        .scrollContentBackground(.hidden)
        .background(.paper)
        .navigationTitle("Sync")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private func connected(_ config: SyncConfig) -> some View {
        let report = model.report
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Text(model.syncing ? "Syncing" : report.message).font(.headline).foregroundStyle(report.state.needsAttention ? Color.accent : Color.ink)
                if let at = report.at {
                    Text("Checked \(at, format: .dateTime.hour().minute().second())").font(.subheadline).monospacedDigit().foregroundStyle(.muted)
                }
            }
            Button("Sync now") { Task { await model.sync() } }.disabled(model.syncing)
            if report.state == .held {
                Button("Delete them anyway", role: .destructive) { Task { await model.sync(allowDeletes: true) } }
            }
        }
        .listRowBackground(Color.ground)
        if !report.conflicts.isEmpty {
            Section("Both versions kept") {
                ForEach(report.conflicts, id: \.self) { path in Button(Notebook.title(path)) { open(path) } }
            }
            .listRowBackground(Color.ground)
        }
        if !report.issues.isEmpty {
            Section("Not synced") {
                ForEach(report.issues, id: \.self) { issue in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(issue.path)
                        Text(issue.message).font(.subheadline).foregroundStyle(.muted)
                    }
                }
            }
            .listRowBackground(Color.ground)
        }
        Section {
            EncryptionStatus(config: config)
            LabeledContent("Vault", value: config.vault)
            LabeledContent("Server", value: config.endpoint.host() ?? "")
            Button("Disconnect", role: .destructive) { leaving = true }
                .confirmationDialog("Disconnect this iPhone?", isPresented: $leaving, titleVisibility: .visible) {
                    Button("Disconnect", role: .destructive) { Task { await model.disconnect() } }
                } message: { Text("Notes stay on this iPhone and on the server.") }
        }
        .listRowBackground(Color.ground)
    }

    @ViewBuilder private var setup: some View {
        Section {
            PasteButton(payloadType: String.self) { text in Task { @MainActor in await paste(text.first ?? "") } }
                .buttonBorderShape(.capsule)
                .tint(Color.fill)
                .listRowBackground(Color.clear)
                .listRowInsets(.init(top: 0, leading: 20, bottom: 0, trailing: 20)) // under the text above
        } header: {
            Text("For encrypted sync, run **hematite sync pair** on the Mac. Then paste here.").font(.body).foregroundStyle(.ink).textCase(nil).padding(.bottom, 8)
        } footer: {
            VStack(alignment: .leading, spacing: 8) {
                if let problem { Text(problem).font(.subheadline).foregroundStyle(.tint) }
                if let link = model.link { Text("“\(link.folder ?? link.vault)” syncs now. One vault syncs at a time, so connecting another ends that. Its notes stay.").font(.subheadline) }
            }
        }
        Section("Legacy setup without encryption") {
            TextField("Server", text: $endpoint, prompt: hint("https://server")).keyboardType(.URL).textContentType(.URL)
            TextField("Vault", text: $vault, prompt: hint("Vault"))
            SecureField("Token", text: $token, prompt: hint("Token"))
            Button("Connect without encryption") { Task { await connect(.init(endpoint: endpoint, vault: vault, token: token)) } }
                .disabled(busy || endpoint.isEmpty || vault.isEmpty || token.isEmpty)
        }
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .listRowBackground(Color.ground)
    }
    private func hint(_ text: String) -> Text { Text(text).foregroundStyle(.muted) }
    private func paste(_ text: String) async {
        guard let p = try? JSONDecoder().decode(Pairing.self, from: Data(text.utf8)) else {
            problem = "The clipboard holds no Hematite setup."
            return
        }
        await connect(p)
    }
    private func connect(_ p: Pairing) async {
        busy = true
        defer { busy = false }
        do {
            try await model.pair(p)
            problem = nil
            token = ""
        } catch { problem = error.localizedDescription }
    }
}
