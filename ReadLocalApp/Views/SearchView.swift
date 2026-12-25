import ReadLocalCore
import SwiftUI

struct SearchView: View {
    @Environment(ReadLocalViewModel.self) private var viewModel

    enum SearchScope: String, CaseIterable {
        case all = "All"
        case inbox = "Inbox"
        case archive = "Archive"
        case favorites = "Favorites"
    }

    @State private var query = ""
    @State private var scope: SearchScope = .all

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Scope", selection: $scope) {
                    ForEach(SearchScope.allCases, id: \.self) { s in
                        Text(s.rawValue).tag(s)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.vertical, 8)

                List {
                    if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        ContentUnavailableView(
                            "Full-Text Offline Search",
                            systemImage: "magnifyingglass",
                            description: Text("Search across article bodies, code blocks, tags, highlights, and notes — completely offline.")
                        )
                        .listRowBackground(Color.clear)
                    } else if viewModel.searchResults.isEmpty {
                        ContentUnavailableView.search(text: query)
                            .listRowBackground(Color.clear)
                    } else {
                        ForEach(viewModel.searchResults) { result in
                            NavigationLink(value: result.article.id) {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(result.article.title)
                                        .font(.headline)
                                        .lineLimit(2)

                                    if let snippet = result.snippet {
                                        Text(snippet)
                                            .font(.subheadline)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(3)
                                    }

                                    HStack(spacing: 6) {
                                        ForEach(result.matchedFields, id: \.self) { field in
                                            Text(badgeLabel(for: field))
                                                .font(.caption2.weight(.semibold))
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(Color.accentColor.opacity(0.15))
                                                .foregroundStyle(Color.accentColor)
                                                .clipShape(Capsule())
                                        }
                                    }
                                }
                                .padding(.vertical, 4)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Search")
            .navigationDestination(for: UUID.self) { articleID in
                ReaderView(articleID: articleID)
            }
            .searchable(text: $query, prompt: "Search articles, code, tags, highlights...")
            .task(id: "\(query)|\(scope.rawValue)") {
                let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty {
                    await viewModel.performSearch(query: "", status: nil, favoritesOnly: false)
                    return
                }
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled else { return }
                await runSearch()
            }
        }
    }

    private func runSearch() async {
        let status: ReadingStatus?
        let favoritesOnly: Bool
        switch scope {
        case .all:
            status = nil
            favoritesOnly = false
        case .inbox:
            status = .inbox
            favoritesOnly = false
        case .archive:
            status = .archive
            favoritesOnly = false
        case .favorites:
            status = nil
            favoritesOnly = true
        }
        await viewModel.performSearch(query: query, status: status, favoritesOnly: favoritesOnly)
    }

    private func badgeLabel(for field: SearchMatchField) -> String {
        switch field {
        case .title: return "Title"
        case .author: return "Author"
        case .body: return "Body"
        case .codeBlock: return "Code"
        case .tag: return "Tag"
        case .highlight: return "Highlight"
        case .note: return "Note"
        }
    }
}
