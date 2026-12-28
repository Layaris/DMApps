import SwiftUI

@main
struct ScreenLingoApp: App {
    @State private var model = AppModel.make()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .onOpenURL { model.open($0) }
                .onChange(of: phase) { _, phase in
                    if phase == .active { model.takeShared() }
                    if phase == .background { Task { await model.center.cache.save() } }
                }
        }
    }
}
