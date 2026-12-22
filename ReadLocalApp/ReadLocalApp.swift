import SwiftUI

@main
struct ReadLocalApp: App {
    @State private var viewModel = ReadLocalViewModel()
    @State private var preferences = ReaderPreferences()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            MainTabView()
                .environment(viewModel)
                .environment(preferences)
                .task {
                    await viewModel.bootstrap()
                }
                .onChange(of: scenePhase) { _, newPhase in
                    if newPhase == .active {
                        Task {
                            await viewModel.checkShareQueue()
                        }
                    }
                }
        }
    }
}
