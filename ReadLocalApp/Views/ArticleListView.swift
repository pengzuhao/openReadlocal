import ReadLocalCore
import SwiftUI

struct ArticleListView: View {
    @Environment(ReadLocalViewModel.self) private var viewModel

    let status: ReadingStatus
    let navigationTitle: String

    @State private var favoritesOnly = false
    @State private var selectedTag: String?
    @State private var showAddSheet = false

    private var filteredArticles: [Article] {
        viewModel.articles(status: status, favoritesOnly: favoritesOnly, selectedTag: selectedTag)
    }

    var body: some View {
        NavigationStack {
            List {
                if let banner = viewModel.statusBanner {
                    Section {
                        HStack {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                            Text(banner)
                                .font(.footnote)
                            Spacer()
                            Button {
                                viewModel.statusBanner = nil
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if status == .inbox && viewModel.pendingShareCount > 0 {
                    Section {
                        HStack {
                            Image(systemName: "square.and.arrow.down.on.square")
                                .foregroundStyle(.tint)
                            Text("\(viewModel.pendingShareCount) link(s) waiting in Share Queue")
                                .font(.subheadline)
                            Spacer()
                            Button("Import") {
                                Task { await viewModel.drainShareQueue() }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }
                }

                filterBarSection

                if filteredArticles.isEmpty {
                    ContentUnavailableView {
                        Label(
                            favoritesOnly ? "No Favorite Articles" : (status == .inbox ? "Inbox Zero" : "Archive Empty"),
                            systemImage: status == .inbox ? "tray" : "archivebox"
                        )
                    } description: {
                        Text(status == .inbox
                             ? "Save a web URL, paste HTML/Markdown, or subscribe to an RSS feed."
                             : "Archived articles stay available offline with all highlights intact.")
                    } actions: {
                        if status == .inbox {
                            Button("Add Article") {
                                showAddSheet = true
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                    .listRowBackground(Color.clear)
                } else {
                    ForEach(filteredArticles) { article in
                        NavigationLink(value: article.id) {
                            ArticleRowView(article: article)
                        }
                        .swipeActions(edge: .leading, allowsFullSwipe: true) {
                            Button {
                                Task { await viewModel.toggleStatus(for: article.id) }
                            } label: {
                                Label(
                                    status == .inbox ? "Archive" : "Move to Inbox",
                                    systemImage: status == .inbox ? "archivebox" : "tray.and.arrow.down"
                                )
                            }
                            .tint(status == .inbox ? .indigo : .blue)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                Task { await viewModel.deleteArticle(id: article.id) }
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }

                            Button {
                                Task { await viewModel.toggleFavorite(for: article.id) }
                            } label: {
                                Label(
                                    article.isFavorite ? "Unstar" : "Favorite",
                                    systemImage: article.isFavorite ? "star.slash" : "star.fill"
                                )
                            }
                            .tint(.orange)
                        }
                    }
                }
            }
            .navigationTitle(navigationTitle)
            .navigationDestination(for: UUID.self) { articleID in
                ReaderView(articleID: articleID)
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showAddSheet = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Add Article")
                }
            }
            .sheet(isPresented: $showAddSheet) {
                AddArticleSheetView()
            }
        }
    }

    @ViewBuilder
    private var filterBarSection: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    FilterChip(
                        title: "Favorites",
                        systemImage: favoritesOnly ? "star.fill" : "star",
                        isSelected: favoritesOnly
                    ) {
                        favoritesOnly.toggle()
                    }

                    if !viewModel.allTags.isEmpty {
                        FilterChip(
                            title: "All Tags",
                            systemImage: "tag",
                            isSelected: selectedTag == nil
                        ) {
                            selectedTag = nil
                        }

                        ForEach(viewModel.allTags, id: \.self) { tag in
                            FilterChip(
                                title: "#\(tag)",
                                systemImage: nil,
                                isSelected: selectedTag == tag
                            ) {
                                selectedTag = (selectedTag == tag) ? nil : tag
                            }
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
        }
    }
}

private struct FilterChip: View {
    let title: String
    let systemImage: String?
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.caption2)
                }
                Text(title)
                    .font(.caption.weight(.medium))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(isSelected ? Color.accentColor : Color(.secondarySystemFill))
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}
