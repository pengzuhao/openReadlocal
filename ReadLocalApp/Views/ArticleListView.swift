import ReadLocalCore
import SwiftUI

struct ArticleListView: View {
    @Environment(ReadLocalViewModel.self) private var viewModel

    let status: ReadingStatus
    let navigationTitle: String

    @State private var favoritesOnly = false
    @State private var selectedTag: String?
    @State private var showAddSheet = false
    @State private var pendingDeleteArticle: Article?

    private var hasActiveFilters: Bool {
        favoritesOnly || selectedTag != nil
    }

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
                            Button {
                                Task { await viewModel.drainShareQueue() }
                            } label: {
                                if viewModel.isDrainingShareQueue {
                                    ProgressView()
                                        .controlSize(.small)
                                } else {
                                    Text("Import")
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(viewModel.isDrainingShareQueue)
                        }
                    }
                }

                filterBarSection

                if filteredArticles.isEmpty {
                    ContentUnavailableView {
                        Label(
                            hasActiveFilters
                                ? "No Matching Articles"
                                : (status == .inbox ? "Inbox Zero" : "Archive Empty"),
                            systemImage: hasActiveFilters ? "line.3.horizontal.decrease.circle" : (status == .inbox ? "tray" : "archivebox")
                        )
                    } description: {
                        Text(hasActiveFilters
                             ? "No articles match the active favorite or tag filter."
                             : (status == .inbox
                                ? "Save a web URL, paste HTML/Markdown, or subscribe to an RSS feed."
                                : "Archived articles stay available offline with all highlights intact."))
                    } actions: {
                        if hasActiveFilters {
                            Button("Clear Filters") {
                                favoritesOnly = false
                                selectedTag = nil
                            }
                            .buttonStyle(.borderedProminent)
                        } else if status == .inbox {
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
                                pendingDeleteArticle = article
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
            .refreshable {
                await viewModel.checkShareQueue()
                try? await viewModel.refreshFromStore()
            }
            .confirmationDialog(
                "Delete Article?",
                isPresented: Binding(
                    get: { pendingDeleteArticle != nil },
                    set: { if !$0 { pendingDeleteArticle = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("Delete Permanently", role: .destructive) {
                    if let article = pendingDeleteArticle {
                        pendingDeleteArticle = nil
                        Task { await viewModel.deleteArticle(id: article.id) }
                    }
                }
                Button("Cancel", role: .cancel) {
                    pendingDeleteArticle = nil
                }
            } message: {
                Text("This permanently deletes \"\(pendingDeleteArticle?.title ?? "this article")\" and all of its highlights.")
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
