import ReadLocalCore
import SwiftUI
import UniformTypeIdentifiers

struct FeedsView: View {
    @Environment(ReadLocalViewModel.self) private var viewModel

    @State private var showAddFeedSheet = false
    @State private var showOPMLFileImporter = false
    @State private var showPasteOPMLSheet = false
    @State private var exportedOPMLURL: URL?
    @State private var showExportShareSheet = false
    @State private var pendingDeleteSubscription: FeedSubscription?

    private var opmlContentTypes: [UTType] {
        var types: [UTType] = [.xml, .plainText]
        if let opmlType = UTType(filenameExtension: "opml") {
            types.insert(opmlType, at: 0)
        }
        return types
    }

    var body: some View {
        NavigationStack {
            List {
                if viewModel.subscriptions.isEmpty {
                    ContentUnavailableView {
                        Label("No RSS / Atom Feeds", systemImage: "dot.radiowaves.up.forward")
                    } description: {
                        Text("Subscribe to RSS 2.0 or Atom 1.0 feeds, or import an OPML 2.0 subscription list for clean offline reading.")
                    } actions: {
                        HStack(spacing: 12) {
                            Button("Add Feed") {
                                showAddFeedSheet = true
                            }
                            .buttonStyle(.borderedProminent)

                            Button("Import OPML") {
                                showOPMLFileImporter = true
                            }
                            .buttonStyle(.bordered)
                        }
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

                    Menu {
                        Button {
                            showOPMLFileImporter = true
                        } label: {
                            Label("Import OPML File…", systemImage: "square.and.arrow.down")
                        }

                        Button {
                            showPasteOPMLSheet = true
                        } label: {
                            Label("Paste OPML XML…", systemImage: "doc.on.clipboard")
                        }

                        Divider()

                        Button {
                            exportOPML()
                        } label: {
                            Label("Export OPML 2.0…", systemImage: "square.and.arrow.up")
                        }
                        .disabled(viewModel.subscriptions.isEmpty)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("OPML Import and Export")

                    Button {
                        showAddFeedSheet = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Add RSS Feed")
                }
            }
            .fileImporter(
                isPresented: $showOPMLFileImporter,
                allowedContentTypes: opmlContentTypes,
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    if let fileURL = urls.first {
                        Task {
                            _ = await viewModel.importOPML(from: fileURL)
                        }
                    }
                case .failure(let error):
                    viewModel.errorMessage = "Could not open OPML file: \(error.localizedDescription)"
                }
            }
            .sheet(isPresented: $showAddFeedSheet) {
                AddFeedSheetView()
            }
            .sheet(isPresented: $showPasteOPMLSheet) {
                PasteOPMLSheetView()
            }
            .sheet(isPresented: $showExportShareSheet) {
                if let exportedOPMLURL {
                    ShareSheetView(activityItems: [exportedOPMLURL])
                } else {
                    ShareSheetView(activityItems: [viewModel.exportSubscriptionsOPML()])
                }
            }
        }
    }

    private func exportOPML() {
        do {
            exportedOPMLURL = try viewModel.makeOPMLExportFileURL()
            showExportShareSheet = true
        } catch {
            exportedOPMLURL = nil
            showExportShareSheet = true
        }
    }
}

private struct PasteOPMLSheetView: View {
    @Environment(ReadLocalViewModel.self) private var viewModel
    @Environment(\.dismiss) private var dismiss

    @State private var opmlText = ""
    @State private var isImporting = false
    @State private var inlineError: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("OPML 2.0 XML") {
                    TextEditor(text: $opmlText)
                        .font(.system(size: 12, design: .monospaced))
                        .frame(minHeight: 200)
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
            .navigationTitle("Import OPML XML")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(isImporting)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        submit()
                    } label: {
                        if isImporting {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Text("Import")
                        }
                    }
                    .disabled(isImporting || opmlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func submit() {
        inlineError = nil
        isImporting = true
        Task {
            defer { isImporting = false }
            let ok = await viewModel.importOPML(xmlString: opmlText)
            if ok {
                dismiss()
            } else {
                inlineError = viewModel.errorMessage ?? "Invalid OPML XML."
                viewModel.errorMessage = nil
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
