import SwiftUI

struct EncryptionStatus: View {
    let config: SyncConfig

    var body: some View {
        if config.encryption != nil {
            Label("End-to-end encrypted", systemImage: "lock.fill")
                .foregroundStyle(.ink)
        } else {
            VStack(alignment: .leading, spacing: 5) {
                Label("Unencrypted sync", systemImage: "lock.open")
                    .foregroundStyle(.ink)
                Text("The server can read your notes. Run **hematite sync encrypt** on the Mac and pair again.")
                    .font(.subheadline)
                    .foregroundStyle(.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
