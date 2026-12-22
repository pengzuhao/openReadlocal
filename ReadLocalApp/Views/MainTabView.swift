import ReadLocalCore
import SwiftUI

struct MainTabView: View {
    @Environment(ReadLocalViewModel.self) private var viewModel

    var body: some View {
        @Bindable var vm = viewModel

        TabView {
            ArticleListView(status: .inbox, navigationTitle: "Inbox")
                .tabItem {
                    Label("Inbox", systemImage: "tray.full")
                }

            ArticleListView(status: .archive, navigationTitle: "Archive")
                .tabItem {
                    Label("Archive", systemImage: "archivebox")
                }

            FeedsView()
                .tabItem {
                    Label("Feeds", systemImage: "dot.radiowaves.up.forward")
                }

            SearchView()
                .tabItem {
                    Label("Search", systemImage: "magnifyingglass")
                }
        }
        .alert("ReadLocal", isPresented: Binding(
            get: { vm.errorMessage != nil },
            set: { if !$0 { vm.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {
                vm.errorMessage = nil
            }
        } message: {
            Text(vm.errorMessage ?? "")
        }
    }
}
