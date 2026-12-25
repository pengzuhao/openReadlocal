import Foundation
import ReadLocalCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

private struct ExtractedSharePayload: Sendable {
    let url: URL
    let title: String?
}

@MainActor
final class ShareViewController: UIViewController {
    private let shareQueue = ShareQueueStore(appGroupIdentifier: ShareQueueStore.defaultAppGroupIdentifier)
    private let viewState = ShareExtensionState()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        let rootView = ShareExtensionSheetView(
            state: viewState,
            onSave: { [weak self] in
                Task { @MainActor [weak self] in
                    await self?.persistCurrentSelection(andComplete: false)
                }
            },
            onDone: { [weak self] in
                Task { @MainActor [weak self] in
                    await self?.persistCurrentSelection(andComplete: true)
                }
            },
            onCancel: { [weak self] in
                Task { @MainActor [weak self] in
                    await self?.cancelShare()
                }
            }
        )

        let hosting = UIHostingController(rootView: rootView)
        hosting.view.backgroundColor = .clear
        hosting.view.translatesAutoresizingMaskIntoConstraints = false

        addChild(hosting)
        view.addSubview(hosting.view)
        NSLayoutConstraint.activate([
            hosting.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hosting.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            hosting.view.topAnchor.constraint(equalTo: view.topAnchor),
            hosting.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        hosting.didMove(toParent: self)

        Task { @MainActor [weak self] in
            await self?.extractAndAutoSave()
        }
    }

    // MARK: - Extraction & Queue Persistence

    private func extractAndAutoSave() async {
        viewState.phase = .extracting

        guard let payload = await extractPayloadFromContext() else {
            viewState.phase = .failed("No valid web URL found in shared item.")
            return
        }

        viewState.url = payload.url
        viewState.titleText = payload.title ?? payload.url.host() ?? payload.url.absoluteString

        do {
            let existingKeys = Set((try? await shareQueue.pendingItems())?.map { FeedEntry.canonicalURLKey($0.url) } ?? [])
            let targetKey = FeedEntry.canonicalURLKey(payload.url)
            let item = try await shareQueue.enqueue(
                url: payload.url,
                title: viewState.titleText,
                note: nil,
                tags: []
            )
            viewState.savedItemID = item.id
            viewState.didCreateNewItem = !existingKeys.contains(targetKey)
            viewState.phase = .saved
            viewState.statusNote = viewState.didCreateNewItem
                ? "Saved to ReadLocal offline queue"
                : "Already in ReadLocal offline queue"
        } catch {
            viewState.phase = .failed("Failed to write to ReadLocal App Group: \(error.localizedDescription)")
        }
    }

    private func persistCurrentSelection(andComplete: Bool) async {
        guard let url = viewState.url else {
            if andComplete {
                extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
            }
            return
        }

        let allTags = viewState.resolvedTags
        let trimmedTitle = viewState.titleText.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedNote = viewState.noteText.trimmingCharacters(in: .whitespacesAndNewlines)

        do {
            let updated = try await shareQueue.upsert(
                id: viewState.savedItemID,
                url: url,
                title: trimmedTitle.isEmpty ? nil : trimmedTitle,
                note: trimmedNote.isEmpty ? nil : trimmedNote,
                tags: allTags
            )
            viewState.savedItemID = updated.id
            viewState.phase = .saved
            viewState.hasUnsavedEdits = false
            viewState.statusNote = allTags.isEmpty
                ? "Saved to ReadLocal offline queue"
                : "Saved with \(allTags.count) tag(s)"

            if andComplete {
                extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
            }
        } catch {
            viewState.phase = .failed("Could not save changes: \(error.localizedDescription)")
        }
    }

    private func cancelShare() async {
        if viewState.didCreateNewItem, let savedID = viewState.savedItemID {
            try? await shareQueue.remove(id: savedID)
            viewState.savedItemID = nil
        }
        let error = NSError(
            domain: "dev.mymacs.readlocal.ShareExtension",
            code: NSUserCancelledError,
            userInfo: nil
        )
        extensionContext?.cancelRequest(withError: error)
    }

    private func extractPayloadFromContext() async -> ExtractedSharePayload? {
        guard let inputItems = extensionContext?.inputItems as? [NSExtensionItem] else {
            return nil
        }

        var fallbackTitle: String?

        for extensionItem in inputItems {
            if fallbackTitle == nil {
                let candidate = extensionItem.attributedTitle?.string
                    ?? extensionItem.attributedContentText?.string
                let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines)
                if let trimmed, !trimmed.isEmpty, Self.extractFirstHTTPURL(from: trimmed) == nil {
                    fallbackTitle = trimmed
                }
            }

            guard let attachments = extensionItem.attachments else { continue }

            // 1. Safari / WebKit preprocessing property list
            for provider in attachments where provider.hasItemConformingToTypeIdentifier(UTType.propertyList.identifier) {
                if let payload = await loadItem(from: provider, typeIdentifier: UTType.propertyList.identifier) {
                    return ExtractedSharePayload(url: payload.url, title: payload.title ?? fallbackTitle)
                }
            }

            // 2. Direct URL item
            for provider in attachments where provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                if let payload = await loadItem(from: provider, typeIdentifier: UTType.url.identifier) {
                    return ExtractedSharePayload(url: payload.url, title: payload.title ?? fallbackTitle)
                }
            }

            // 3. Plain text containing URL + optional title text
            for provider in attachments where provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                if let payload = await loadItem(from: provider, typeIdentifier: UTType.plainText.identifier) {
                    return ExtractedSharePayload(url: payload.url, title: payload.title ?? fallbackTitle)
                }
            }
        }

        return nil
    }

    private func loadItem(from provider: NSItemProvider, typeIdentifier: String) async -> ExtractedSharePayload? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: typeIdentifier, options: nil) { item, _ in
                let parsed = Self.parseLoadedItem(item, typeIdentifier: typeIdentifier)
                continuation.resume(returning: parsed)
            }
        }
    }

    nonisolated private static func parseLoadedItem(
        _ item: (any NSSecureCoding)?,
        typeIdentifier: String
    ) -> ExtractedSharePayload? {
        if typeIdentifier == UTType.propertyList.identifier,
           let dict = item as? [String: Any],
           let results = dict[NSExtensionJavaScriptPreprocessingResultsKey] as? [String: Any] {
            let rawURL = (results["URL"] as? String) ?? (results["url"] as? String)
            let rawTitle = (results["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let rawURL, let url = validatedHTTPURL(rawURL) {
                return ExtractedSharePayload(
                    url: url,
                    title: (rawTitle?.isEmpty == false) ? rawTitle : nil
                )
            }
        }

        if typeIdentifier == UTType.url.identifier {
            if let url = item as? URL, isHTTPURL(url) {
                return ExtractedSharePayload(url: url, title: nil)
            }
            if let rawString = item as? String, let url = validatedHTTPURL(rawString) {
                return ExtractedSharePayload(url: url, title: nil)
            }
            if let data = item as? Data,
               let rawString = String(data: data, encoding: .utf8),
               let url = validatedHTTPURL(rawString) {
                return ExtractedSharePayload(url: url, title: nil)
            }
        }

        if typeIdentifier == UTType.plainText.identifier,
           let text = item as? String {
            if let url = extractFirstHTTPURL(from: text) {
                let remainingTitle = text
                    .replacingOccurrences(of: url.absoluteString, with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let cleanedTitle = remainingTitle.isEmpty ? nil : String(remainingTitle.prefix(140))
                return ExtractedSharePayload(url: url, title: cleanedTitle)
            }
        }

        return nil
    }

    nonisolated private static func isHTTPURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host(), !host.isEmpty else {
            return false
        }
        return true
    }

    nonisolated private static func validatedHTTPURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), isHTTPURL(url) else {
            return nil
        }
        return url
    }

    nonisolated private static func extractFirstHTTPURL(from text: String) -> URL? {
        if let direct = validatedHTTPURL(text) {
            return direct
        }
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
            return nil
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        for match in detector.matches(in: text, options: [], range: range) {
            if let url = match.url, isHTTPURL(url) {
                return url
            }
        }
        return nil
    }
}

// MARK: - SwiftUI Compact Confirmation Sheet

@Observable
@MainActor
private final class ShareExtensionState {
    enum Phase: Equatable {
        case extracting
        case saved
        case failed(String)
    }

    var phase: Phase = .extracting
    var url: URL?
    var titleText: String = ""
    var noteText: String = ""
    var customTagInput: String = ""
    var selectedTags: Set<String> = []
    var savedItemID: UUID?
    var didCreateNewItem: Bool = false
    var statusNote: String = ""
    var hasUnsavedEdits: Bool = false

    let suggestedTags = ["read-later", "swift", "engineering", "reference", "weekend"]

    var resolvedTags: [String] {
        var tags = Array(selectedTags)
        let extra = customTagInput
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        tags.append(contentsOf: extra)
        return Article.normalizeTags(tags)
    }
}

private struct ShareExtensionSheetView: View {
    @Bindable var state: ShareExtensionState
    let onSave: () -> Void
    let onDone: () -> Void
    let onCancel: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    statusBanner

                    if let url = state.url {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("ARTICLE")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)

                            TextField("Title", text: $state.titleText)
                                .font(.headline)
                                .textFieldStyle(.roundedBorder)
                                .onChange(of: state.titleText) { _, _ in
                                    state.hasUnsavedEdits = true
                                }

                            Label(url.absoluteString, systemImage: "link")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        .padding(14)
                        .background(Color(.secondarySystemGroupedBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                        VStack(alignment: .leading, spacing: 10) {
                            Text("QUICK TAGS (OPTIONAL)")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(state.suggestedTags, id: \.self) { tag in
                                        let isSelected = state.selectedTags.contains(tag)
                                        Button {
                                            if isSelected {
                                                state.selectedTags.remove(tag)
                                            } else {
                                                state.selectedTags.insert(tag)
                                            }
                                            state.hasUnsavedEdits = true
                                        } label: {
                                            Text("#\(tag)")
                                                .font(.caption.weight(.medium))
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 6)
                                                .background(isSelected ? Color.accentColor : Color(.tertiarySystemFill))
                                                .foregroundStyle(isSelected ? Color.white : Color.primary)
                                                .clipShape(Capsule())
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }

                            TextField("More tags (comma-separated)", text: $state.customTagInput)
                                .font(.subheadline)
                                .textFieldStyle(.roundedBorder)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .onChange(of: state.customTagInput) { _, _ in
                                    state.hasUnsavedEdits = true
                                }

                            TextField("Quick note (optional)", text: $state.noteText, axis: .vertical)
                                .font(.subheadline)
                                .lineLimit(2...3)
                                .textFieldStyle(.roundedBorder)
                                .onChange(of: state.noteText) { _, _ in
                                    state.hasUnsavedEdits = true
                                }
                        }
                        .padding(14)
                        .background(Color(.secondarySystemGroupedBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                        if state.hasUnsavedEdits {
                            Button {
                                onSave()
                            } label: {
                                Label("Save Tags & Note", systemImage: "checkmark.circle.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Save to ReadLocal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        onCancel()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        onDone()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }

    @ViewBuilder
    private var statusBanner: some View {
        switch state.phase {
        case .extracting:
            HStack(spacing: 10) {
                ProgressView()
                Text("Extracting link for ReadLocal…")
                    .font(.subheadline)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 10))

        case .saved:
            HStack(spacing: 10) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.title3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(state.statusNote.isEmpty ? "Saved to ReadLocal" : state.statusNote)
                        .font(.subheadline.weight(.semibold))
                    Text("Open ReadLocal to download full offline content.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.green.opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: 10))

        case .failed(let message):
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .font(.title3)
                Text(message)
                    .font(.subheadline)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
    }
}
