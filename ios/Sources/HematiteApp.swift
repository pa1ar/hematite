import SwiftUI

@main
struct HematiteApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            Shell()
                .environment(model)
                .preferredColorScheme(Palette.named(model.prefs.theme).light ? .light : .dark)
                .task(id: phase) { if phase == .active { await model.stayCurrent() } }
        }
        .onChange(of: phase) { _, now in
            guard now == .background else { return }
            // iOS grants a few seconds, enough to send the last edit.
            let work = Task {
                await model.flush()
                await model.sync(quiet: true)
            }
            let id = UIApplication.shared.beginBackgroundTask { work.cancel() }
            Task {
                await work.value
                UIApplication.shared.endBackgroundTask(id)
            }
        }
    }
}
