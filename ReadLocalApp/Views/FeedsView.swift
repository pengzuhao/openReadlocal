import ReadLocalCore
import SwiftUI

struct FeedsView: View {
    @Environment(ReadLocalViewModel.self) private var viewModel

    @State private var showAddFeedSheet = false
    @State private var pendingDeleteSubscription: FeedSubscription?

    var body: some View {
        NavigationStack {
            List {
                if viewModel.subscriptions.isEmpty {
                    ContentUnavailableView {
                        Label("No RSS / Atom Feeds", systemImage: "dot.radiowaves.up.forward")
                    } description: {
                        Text("Subscribe to RSS 2.0 or Atom 1.0 feeds to download clean offline articles with automatic deduplication.")
                    } actions: {
                        Button("Add Feed") {
                            showAddFeedSheet = true
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .listRowBackground(Color.clear)
                } else {
                    ForEach(viewModel.subscriptions) { sub in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(sub.title)
                                .font(.headline)
                            Text(sub.feedURL.absoluteString)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)

                            HStack(spacing: 8) {
                                if let synced = sub.lastSyncedAt {
                                    Text("Synced \(synced.formatted(date: .abbreviated, time: .shortened))")
                                } else {
                                    Text("Never synced")
                                }
                                if !sub.defaultTags.isEmpty {
                                    Text("·")
                                    Text(sub.defaultTags.map { "#\($0)" }.joined(separator: " "))
                                }
                            }
                            .font(.caption2)
                            .foregroundStyle(.secondary)

                            if let err = sub.lastError {
                                Text(err)
                                    .font(.caption2)
                                    .foregroundStyle(.red)
                                    .lineLimit(2)
                            }
                        }
                        .padding(.vertical, 4)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                pendingDeleteSubscription = sub
                            } label: {
                                Label("Unsubscribe", systemImage: "trash")
                            }
                        }
                    }
                }
            }
            .refreshable {
                await viewModel.refreshAllFeeds()
            }
            .confirmationDialog(
                "Unsubscribe from Feed?",
                isPresented: Binding(
                    get: { pendingDeleteSubscription != nil },
                    set: { if !$0 { pendingDeleteSubscription = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("Unsubscribe", role: .destructive) {
                    if let sub = pendingDeleteSubscription {
                        pendingDeleteSubscription = nil
                        Task { await viewModel.deleteSubscription(id: sub.id) }
                    }
                }
                Button("Cancel", role: .cancel) {
                    pendingDeleteSubscription = nil
                }
            } message: {
                Text("Previously downloaded articles from \"\(pendingDeleteSubscription?.title ?? "this feed")\" will remain in your library.")
            }
            .navigationTitle("RSS Feeds")
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if !viewModel.subscriptions.isEmpty {
                        Button {
                            Task { await viewModel.refreshAllFeeds() }
                        } label: {
                            if viewModel.isSyncingFeeds {
                                ProgressView()
                            } else {
                                Image(systemName: "arrow.clockwise")
                            }
                        }
                        .disabled(viewModel.isSyncingFeeds)
                        .accessibilityLabel("Refresh All Feeds")
                    }

                    Button {
                        showAddFeedSheet = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Add RSS Feed")
                }
            }
            .sheet(isPresented: $showAddFeedSheet) {
                AddFeedSheetView()
            }
        }
    }
}

private struct AddFeedSheetView: View {
    @Environment(ReadLocalViewModel.self) private var viewModel
    @Environment(\.dismiss) private var dismiss

    enum ImportMode: String, CaseIterable {
        case url = "Feed URL"
        case xml = "Paste XML"
    }

    @State private var mode: ImportMode = .url
    @State private var feedURLText = ""
    @State private var titleOverride = ""
    @State private var rawXMLText = ""
    @State private var tagsText = ""
    @State private var isSubmitting = false
    @State private var inlineError: String?

    private var parsedTags: [String] {
        tagsText.split(separator: ",").map { String($0) }
    }

    var body: some View {
        NavigationStack {
            Form {
                Picker("Source", selection: $mode) {
                    ForEach(ImportMode.allCases, id: \.self) { m in
                        Text(m.rawValue).tag(m)
                    }
                }
                .pickerStyle(.segmented)

                if mode == .url {
                    Section("RSS 2.0 / Atom 1.0 Feed") {
                        TextField("https://swift.org/atom.xml", text: $feedURLText)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        TextField("Custom title (optional)", text: $titleOverride)
                    }
                } else {
                    Section("Raw RSS / Atom XML (Offline Import)") {
                        TextEditor(text: $rawXMLText)
                            .font(.system(size: 12, design: .monospaced))
                            .frame(minHeight: 160)
                    }
                }

                Section("Default Tags") {
                    TextField("swift, engineering (comma-separated)", text: $tagsText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                if let inlineError {
                    Section {
                        Label(inlineError, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Add RSS Feed")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(isSubmitting)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        submit()
                    } label: {
                        if isSubmitting {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Text("Add")
                        }
                    }
                    .disabled(isSubmitting || (mode == .url ? feedURLText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty : rawXMLText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
                }
            }
        }
    }

    private func submit() {
        inlineError = nil
        isSubmitting = true
        Task {
            defer { isSubmitting = false }
            let ok: Bool
            if mode == .url {
                ok = await viewModel.addSubscription(
                    feedURLString: feedURLText,
                    titleOverride: titleOverride,
                    tags: parsedTags
                )
            } else {
                ok = await viewModel.importRawFeedXML(rawXMLText, tags: parsedTags)
            }
            if ok {
                dismiss()
            } else {
                inlineError = viewModel.errorMessage ?? "Could not add feed."
                viewModel.errorMessage = nil
            }
        }
    }
}
