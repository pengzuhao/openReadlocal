import ReadLocalCore
import SwiftUI
import UIKit

private struct ReaderScrollMetrics: Equatable, Sendable {
    let minY: CGFloat
    let contentHeight: CGFloat
}

private struct ReaderScrollMetricsKey: PreferenceKey {
    static let defaultValue = ReaderScrollMetrics(minY: 0, contentHeight: 0)

    static func reduce(value: inout ReaderScrollMetrics, nextValue: () -> ReaderScrollMetrics) {
        value = nextValue()
    }
}

struct ReaderView: View {
    @Environment(ReadLocalViewModel.self) private var viewModel
    @Environment(ReaderPreferences.self) private var prefs

    let articleID: UUID

    @State private var showTypographySheet = false
    @State private var showHighlightsSheet = false
    @State private var showExportSheet = false
    @State private var quickHighlightQuote: String?
    @State private var inspectedHighlight: Highlight?
    @State private var newTagText = ""

    // Cached parsed Markdown blocks (avoids re-parsing on every scroll progress update)
    @State private var cachedMarkdownSource: String = ""
    @State private var parsedBlocks: [ReaderBlock] = []

    // Automatic scroll reading-progress state
    @State private var readingProgress: Double = 0
    @State private var lastPersistedProgress: Double = 0
    @State private var isDraggingSlider = false
    @State private var progressSaveTask: Task<Void, Never>?

    private var article: Article? {
        viewModel.article(id: articleID)
    }

    var body: some View {
        Group {
            if let article {
                readerScrollBody(for: article)
            } else {
                ContentUnavailableView("Article Removed", systemImage: "doc.questionmark")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let article {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        showTypographySheet = true
                    } label: {
                        Image(systemName: "textformat.size")
                    }
                    .accessibilityLabel("Typography Controls")

                    Button {
                        quickHighlightQuote = nil
                        showHighlightsSheet = true
                    } label: {
                        Image(systemName: "highlighter")
                            .foregroundStyle(article.highlights.isEmpty ? Color.primary : Color.orange)
                    }
                    .accessibilityLabel("Highlights and Notes")

                    Button {
                        showExportSheet = true
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel("Export Markdown")
                }
            }
        }
        .sheet(isPresented: $showTypographySheet) {
            TypographyControlsSheet()
                .presentationDetents([.medium])
        }
        .sheet(isPresented: $showHighlightsSheet) {
            if let article {
                HighlightSheetView(article: article, prefilledQuote: quickHighlightQuote)
            }
        }
        .sheet(item: $inspectedHighlight) { highlight in
            if let article {
                InlineHighlightInspectorSheet(
                    articleID: article.id,
                    highlight: highlight
                )
                .presentationDetents([.medium])
            }
        }
        .sheet(isPresented: $showExportSheet) {
            if let article {
                ExportMarkdownSheetView(article: article)
            }
        }
        .onAppear {
            if let article {
                readingProgress = article.readingProgress
                lastPersistedProgress = article.readingProgress
                updateParsedBlocksIfNeeded(for: article.markdownBody)
            }
        }
        .onChange(of: article?.markdownBody) { _, newBody in
            if let newBody {
                updateParsedBlocksIfNeeded(for: newBody)
            }
        }
        .onDisappear {
            progressSaveTask?.cancel()
            let finalProgress = readingProgress
            if abs(finalProgress - lastPersistedProgress) >= 0.01, let article {
                Task {
                    await viewModel.updateProgress(finalProgress, for: article.id)
                }
            }
        }
    }

    private func updateParsedBlocksIfNeeded(for markdown: String) {
        guard markdown != cachedMarkdownSource else { return }
        cachedMarkdownSource = markdown
        parsedBlocks = MarkdownBlockParser.parse(markdown)
    }

    @ViewBuilder
    private func readerScrollBody(for article: Article) -> some View {
        let blocks = cachedMarkdownSource == article.markdownBody
            ? parsedBlocks
            : MarkdownBlockParser.parse(article.markdownBody)

        ScrollViewReader { scrollProxy in
            VStack(spacing: 0) {
                topProgressBar(progress: readingProgress)

                GeometryReader { viewportGeo in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            Color.clear
                                .frame(height: 0)
                                .id("reader-top-anchor")

                            headerSection(for: article, scrollProxy: scrollProxy)

                            Divider()

                            ForEach(blocks) { block in
                                renderBlock(block, article: article)
                            }

                            Divider()
                                .padding(.top, 8)

                            footerControls(for: article, scrollProxy: scrollProxy)
                        }
                        .padding(.horizontal, 20)
                        .padding(.vertical, 20)
                        .frame(maxWidth: 740, alignment: .leading)
                        .frame(maxWidth: .infinity)
                        .background(
                            GeometryReader { contentGeo in
                                let frame = contentGeo.frame(in: .named("readerScroll"))
                                Color.clear.preference(
                                    key: ReaderScrollMetricsKey.self,
                                    value: ReaderScrollMetrics(
                                        minY: frame.minY,
                                        contentHeight: frame.height
                                    )
                                )
                            }
                        )
                    }
                    .coordinateSpace(name: "readerScroll")
                    .scrollDismissesKeyboard(.interactively)
                    .onPreferenceChange(ReaderScrollMetricsKey.self) { metrics in
                        updateScrollProgress(
                            metrics: metrics,
                            viewportHeight: viewportGeo.size.height,
                            articleID: article.id
                        )
                    }
                }
            }
            .background(prefs.theme.backgroundColor.ignoresSafeArea())
        }
    }

    @ViewBuilder
    private func topProgressBar(progress: Double) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(prefs.theme.cardBackgroundColor)
                Rectangle()
                    .fill(Color.accentColor)
                    .frame(width: max(0, geo.size.width * min(max(progress, 0), 1)))
                    .animation(.easeOut(duration: 0.15), value: progress)
            }
        }
        .frame(height: 3)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Reading progress \(Int(progress * 100)) percent")
    }

    private func updateScrollProgress(
        metrics: ReaderScrollMetrics,
        viewportHeight: CGFloat,
        articleID: UUID
    ) {
        guard !isDraggingSlider else { return }
        let scrollableDistance = metrics.contentHeight - viewportHeight
        guard scrollableDistance > 24 else { return }

        let scrolledOffset = max(0, -metrics.minY)
        let computed = min(max(Double(scrolledOffset / scrollableDistance), 0.0), 1.0)

        // Ignore tiny sub-1% noise unless hitting start/end boundary
        let hitBoundary = (computed <= 0.005 && readingProgress > 0) || (computed >= 0.995 && readingProgress < 1)
        guard hitBoundary || abs(computed - readingProgress) >= 0.008 else { return }

        let rounded = hitBoundary ? (computed >= 0.995 ? 1.0 : 0.0) : computed
        readingProgress = rounded
        scheduleProgressPersist(rounded, for: articleID)
    }

    private func scheduleProgressPersist(_ progress: Double, for articleID: UUID) {
        progressSaveTask?.cancel()
        progressSaveTask = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            guard abs(progress - lastPersistedProgress) >= 0.01
                    || progress == 0
                    || progress == 1 else {
                return
            }
            lastPersistedProgress = progress
            await viewModel.updateProgress(progress, for: articleID)
        }
    }

    @ViewBuilder
    private func headerSection(for article: Article, scrollProxy: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(article.title)
                .font(.system(size: prefs.fontSize * 1.6, weight: .bold, design: prefs.fontFamily.fontDesign))
                .foregroundStyle(prefs.theme.foregroundColor)

            HStack(spacing: 8) {
                if let author = article.author {
                    Text(author)
                        .fontWeight(.medium)
                    Text("·")
                }
                if let host = article.domainHost {
                    Text(host)
                    Text("·")
                }
                Text("\(article.readingTimeMinutes) min read")
                Text("·")
                Text("\(Int(readingProgress * 100))% read")
                    .monospacedDigit()
                if let published = article.publishedAt {
                    Text("·")
                    Text(published.formatted(date: .abbreviated, time: .omitted))
                }
            }
            .font(.caption)
            .foregroundStyle(prefs.theme.secondaryForegroundColor)

            // Quick action strip
            HStack(spacing: 12) {
                Button {
                    Task { await viewModel.toggleFavorite(for: article.id) }
                } label: {
                    Label(article.isFavorite ? "Starred" : "Star", systemImage: article.isFavorite ? "star.fill" : "star")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .tint(article.isFavorite ? .orange : .secondary)

                Button {
                    Task { await viewModel.toggleStatus(for: article.id) }
                } label: {
                    Label(
                        article.status == .inbox ? "Archive" : "Inbox",
                        systemImage: article.status == .inbox ? "archivebox" : "tray"
                    )
                    .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)

                if let url = article.effectiveURL,
                   let scheme = url.scheme?.lowercased(),
                   scheme == "http" || scheme == "https" {
                    Link(destination: url) {
                        Label("Source", systemImage: "safari")
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                }
            }

            if !article.tags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(article.tags, id: \.self) { tag in
                            HStack(spacing: 4) {
                                Text("#\(tag)")
                                Button {
                                    Task { await viewModel.removeTag(tag, from: article.id) }
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.caption2)
                                }
                                .buttonStyle(.plain)
                            }
                            .font(.caption)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(prefs.theme.cardBackgroundColor)
                            .foregroundStyle(prefs.theme.foregroundColor)
                            .clipShape(Capsule())
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func renderBlock(_ block: ReaderBlock, article: Article) -> some View {
        switch block {
        case .heading(_, let level, let text):
            inlineMarkdownText(text, highlights: article.highlights)
                .font(prefs.headingFont(level: level))
                .foregroundStyle(prefs.theme.foregroundColor)
                .padding(.top, level <= 2 ? 10 : 4)
                .textSelection(.enabled)

        case .paragraph(_, let text):
            let matchedHighlights = matchingHighlights(in: text, from: article.highlights)
            VStack(alignment: .leading, spacing: 6) {
                inlineMarkdownText(text, highlights: matchedHighlights)
                    .font(prefs.bodyFont)
                    .lineSpacing(prefs.lineSpacing)
                    .foregroundStyle(prefs.theme.foregroundColor)
                    .textSelection(.enabled)
                    .contextMenu {
                        Button {
                            quickHighlightQuote = text
                            showHighlightsSheet = true
                        } label: {
                            Label("Highlight Paragraph", systemImage: "highlighter")
                        }

                        ForEach(matchedHighlights) { highlight in
                            Button {
                                inspectedHighlight = highlight
                            } label: {
                                Label(
                                    highlight.note == nil ? "Inspect Highlight" : "Inspect Note",
                                    systemImage: "note.text"
                                )
                            }

                            Button(role: .destructive) {
                                Task {
                                    await viewModel.deleteHighlight(id: highlight.id, from: article.id)
                                }
                            } label: {
                                Label("Delete Highlight", systemImage: "trash")
                            }
                        }
                    }

                if !matchedHighlights.isEmpty {
                    inlineHighlightBadges(for: matchedHighlights, articleID: article.id)
                }
            }

        case .codeBlock(_, let language, let code):
            CodeBlockView(
                language: language,
                code: code,
                showLineNumbers: prefs.showCodeLineNumbers,
                isDarkReaderTheme: prefs.theme == .midnight
            )

        case .blockquote(_, let text):
            let matchedHighlights = matchingHighlights(in: text, from: article.highlights)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top, spacing: 12) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(matchedHighlights.first.map { Self.highlightColor(for: $0.color) } ?? Color.accentColor)
                        .frame(width: 4)

                    inlineMarkdownText(text, highlights: matchedHighlights)
                        .font(prefs.bodyFont.italic())
                        .lineSpacing(prefs.lineSpacing)
                        .foregroundStyle(prefs.theme.secondaryForegroundColor)
                        .textSelection(.enabled)
                }
                .padding(.vertical, 6)
                .padding(.horizontal, 12)
                .background(prefs.theme.cardBackgroundColor.opacity(0.6))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .contextMenu {
                    Button {
                        quickHighlightQuote = text
                        showHighlightsSheet = true
                    } label: {
                        Label("Highlight Quote", systemImage: "highlighter")
                    }

                    ForEach(matchedHighlights) { highlight in
                        Button {
                            inspectedHighlight = highlight
                        } label: {
                            Label("Inspect Highlight", systemImage: "note.text")
                        }

                        Button(role: .destructive) {
                            Task {
                                await viewModel.deleteHighlight(id: highlight.id, from: article.id)
                            }
                        } label: {
                            Label("Delete Highlight", systemImage: "trash")
                        }
                    }
                }

                if !matchedHighlights.isEmpty {
                    inlineHighlightBadges(for: matchedHighlights, articleID: article.id)
                }
            }

        case .unorderedList(_, let items):
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .top, spacing: 8) {
                        Text("•")
                            .font(prefs.bodyFont.bold())
                            .foregroundStyle(Color.accentColor)
                        inlineMarkdownText(item, highlights: article.highlights)
                            .font(prefs.bodyFont)
                            .lineSpacing(prefs.lineSpacing * 0.7)
                            .foregroundStyle(prefs.theme.foregroundColor)
                            .textSelection(.enabled)
                    }
                }
            }

        case .orderedList(_, let items):
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(items.enumerated()), id: \.offset) { idx, item in
                    HStack(alignment: .top, spacing: 8) {
                        Text("\(idx + 1).")
                            .font(prefs.bodyFont.monospacedDigit().bold())
                            .foregroundStyle(Color.accentColor)
                        inlineMarkdownText(item, highlights: article.highlights)
                            .font(prefs.bodyFont)
                            .lineSpacing(prefs.lineSpacing * 0.7)
                            .foregroundStyle(prefs.theme.foregroundColor)
                            .textSelection(.enabled)
                    }
                }
            }

        case .table(_, let table):
            MarkdownTableView(table: table, theme: prefs.theme)

        case .image(_, let url, let alt):
            CachedReaderImageView(
                urlString: url,
                alt: alt,
                imageCache: viewModel.imageCache,
                theme: prefs.theme
            )

        case .divider:
            Divider()
                .padding(.vertical, 6)
        }
    }

    @ViewBuilder
    private func inlineHighlightBadges(for highlights: [Highlight], articleID: UUID) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(highlights) { highlight in
                    Button {
                        inspectedHighlight = highlight
                    } label: {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(Self.highlightColor(for: highlight.color))
                                .frame(width: 8, height: 8)
                            if let note = highlight.note {
                                Text(note)
                                    .lineLimit(1)
                            } else {
                                Text("Highlighted · Tap to add note")
                            }
                        }
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(prefs.theme.foregroundColor)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Self.highlightColor(for: highlight.color).opacity(prefs.theme == .midnight ? 0.22 : 0.16))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button {
                            inspectedHighlight = highlight
                        } label: {
                            Label("Edit Note", systemImage: "pencil")
                        }
                        Button(role: .destructive) {
                            Task {
                                await viewModel.deleteHighlight(id: highlight.id, from: articleID)
                            }
                        } label: {
                            Label("Delete Highlight", systemImage: "trash")
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func footerControls(for article: Article, scrollProxy: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Reading Progress")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(prefs.theme.foregroundColor)
                    Spacer()
                    Text("\(Int(readingProgress * 100))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(prefs.theme.secondaryForegroundColor)
                }

                Slider(value: $readingProgress, in: 0...1, step: 0.05) { editing in
                    isDraggingSlider = editing
                    if !editing {
                        lastPersistedProgress = readingProgress
                        Task { await viewModel.updateProgress(readingProgress, for: article.id) }
                    }
                }

                HStack(spacing: 10) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.3)) {
                            scrollProxy.scrollTo("reader-top-anchor", anchor: .top)
                        }
                        readingProgress = 0
                        lastPersistedProgress = 0
                        Task { await viewModel.updateProgress(0, for: article.id) }
                    } label: {
                        Label("Reset & Top", systemImage: "arrow.up.to.line")
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.bordered)

                    if readingProgress < 1.0 {
                        Button {
                            readingProgress = 1.0
                            lastPersistedProgress = 1.0
                            Task { await viewModel.updateProgress(1.0, for: article.id) }
                        } label: {
                            Label("Mark 100% Read", systemImage: "checkmark.circle")
                                .font(.caption.weight(.medium))
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }

            HStack {
                TextField("Add tag (e.g. swift)", text: $newTagText)
                    .textFieldStyle(.roundedBorder)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { submitNewTag(for: article.id) }
                Button("Add") {
                    submitNewTag(for: article.id)
                }
                .buttonStyle(.borderedProminent)
                .disabled(newTagText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            if !article.highlights.isEmpty {
                Button {
                    quickHighlightQuote = nil
                    showHighlightsSheet = true
                } label: {
                    HStack {
                        Image(systemName: "highlighter")
                        Text("View \(article.highlights.count) Highlight(s) & Notes")
                        Spacer()
                        Image(systemName: "chevron.right")
                    }
                    .padding()
                    .background(prefs.theme.cardBackgroundColor)
                    .foregroundStyle(prefs.theme.foregroundColor)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func submitNewTag(for articleID: UUID) {
        let tag = newTagText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tag.isEmpty else { return }
        newTagText = ""
        Task { await viewModel.addTag(tag, to: articleID) }
    }

    // MARK: - Inline Markdown & Highlight Rendering

    private func matchingHighlights(in rawText: String, from highlights: [Highlight]) -> [Highlight] {
        guard !highlights.isEmpty else { return [] }
        let plain = renderedPlainText(for: rawText)
        return highlights.filter { highlight in
            guard !highlight.quote.isEmpty else { return false }
            return plain.range(of: highlight.quote, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                || rawText.range(of: highlight.quote, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }

    private func renderedPlainText(for raw: String) -> String {
        if let attributed = try? AttributedString(
            markdown: raw,
            options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            return String(attributed.characters)
        }
        return raw
    }

    private func inlineMarkdownText(_ raw: String, highlights: [Highlight]) -> Text {
        var attributed: AttributedString
        if let parsed = try? AttributedString(
            markdown: raw,
            options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            attributed = parsed
        } else {
            attributed = AttributedString(raw)
        }

        let tintOpacity = prefs.theme == .midnight ? 0.36 : 0.30
        for highlight in highlights where !highlight.quote.isEmpty {
            let tintColor = Self.highlightColor(for: highlight.color)
            var searchStart = attributed.startIndex
            while searchStart < attributed.endIndex,
                  let range = attributed[searchStart..<attributed.endIndex].range(
                    of: highlight.quote,
                    options: [.caseInsensitive, .diacriticInsensitive]
                  ) {
                attributed[range].backgroundColor = tintColor.opacity(tintOpacity)
                if highlight.note != nil {
                    attributed[range].underlineStyle = .single
                    attributed[range].underlineColor = UIColor(tintColor)
                }
                searchStart = range.upperBound
            }
        }

        return Text(attributed)
    }

    static func highlightColor(for color: HighlightColor) -> Color {
        switch color {
        case .yellow: return .yellow
        case .green: return .green
        case .blue: return .blue
        case .pink: return .pink
        case .purple: return .purple
        }
    }
}

// MARK: - Offline Cached Reader Image View

private struct CachedReaderImageView: View {
    let urlString: String
    let alt: String
    let imageCache: OfflineImageCache
    let theme: ReaderTheme

    private enum LoadState {
        case loading
        case loaded(UIImage)
        case failed(String)
    }

    @State private var state: LoadState = .loading
    @State private var reloadNonce = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch state {
            case .loading:
                ZStack {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(theme.cardBackgroundColor)
                        .frame(height: 180)
                    VStack(spacing: 8) {
                        ProgressView()
                        Text(alt.isEmpty ? "Loading image…" : alt)
                            .font(.caption)
                            .foregroundStyle(theme.secondaryForegroundColor)
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 16)
                    }
                }

            case .loaded(let uiImage):
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
                    )
                    .accessibilityLabel(alt.isEmpty ? "Article image" : alt)

            case .failed(let message):
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Image(systemName: "photo.badge.exclamationmark")
                            .font(.title3)
                            .foregroundStyle(theme.secondaryForegroundColor)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(alt.isEmpty ? "Offline Image Unavailable" : alt)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(theme.foregroundColor)
                                .lineLimit(2)
                            Text(message)
                                .font(.caption2)
                                .foregroundStyle(theme.secondaryForegroundColor)
                                .lineLimit(2)
                        }
                        Spacer()
                        if isRetryableURL {
                            Button("Retry") {
                                reloadNonce += 1
                            }
                            .font(.caption.weight(.medium))
                            .buttonStyle(.bordered)
                        }
                    }
                }
                .padding(12)
                .background(theme.cardBackgroundColor)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }

            if !alt.isEmpty, case .loaded = state {
                Text(alt)
                    .font(.caption.italic())
                    .foregroundStyle(theme.secondaryForegroundColor)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .task(id: "\(urlString)#\(reloadNonce)") {
            await loadImage()
        }
    }

    private var isRetryableURL: Bool {
        guard let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased() else {
            return false
        }
        return scheme == "http" || scheme == "https"
    }

    private func loadImage() async {
        state = .loading
        do {
            let data = try await imageCache.imageData(forURLString: urlString)
            if let image = UIImage(data: data) {
                state = .loaded(image)
            } else {
                state = .failed("Unsupported image format.")
            }
        } catch {
            state = .failed(error.localizedDescription)
        }
    }
}

// MARK: - Inline Highlight Inspector Sheet

private struct InlineHighlightInspectorSheet: View {
    @Environment(ReadLocalViewModel.self) private var viewModel
    @Environment(\.dismiss) private var dismiss

    let articleID: UUID
    let highlight: Highlight

    @State private var noteText: String
    @State private var selectedColor: HighlightColor

    init(articleID: UUID, highlight: Highlight) {
        self.articleID = articleID
        self.highlight = highlight
        _noteText = State(initialValue: highlight.note ?? "")
        _selectedColor = State(initialValue: highlight.color)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Highlighted Passage") {
                    Text("“\(highlight.quote)”")
                        .font(.subheadline)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(ReaderView.highlightColor(for: selectedColor).opacity(0.2))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }

                Section("Color") {
                    HStack(spacing: 14) {
                        ForEach(HighlightColor.allCases) { color in
                            Button {
                                selectedColor = color
                            } label: {
                                Circle()
                                    .fill(ReaderView.highlightColor(for: color))
                                    .frame(width: 26, height: 26)
                                    .overlay(
                                        Circle()
                                            .stroke(Color.primary, lineWidth: selectedColor == color ? 2.5 : 0)
                                    )
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(color.displayName)
                        }
                    }
                }

                Section("Note") {
                    TextField("Add a thought or reference…", text: $noteText, axis: .vertical)
                        .lineLimit(3...6)
                }

                Section {
                    Button(role: .destructive) {
                        Task {
                            await viewModel.deleteHighlight(id: highlight.id, from: articleID)
                            dismiss()
                        }
                    } label: {
                        Label("Delete Highlight", systemImage: "trash")
                    }
                }
            }
            .navigationTitle("Highlight")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        var updated = highlight
                        let trimmed = noteText.trimmingCharacters(in: .whitespacesAndNewlines)
                        updated.note = trimmed.isEmpty ? nil : trimmed
                        updated.color = selectedColor
                        Task {
                            await viewModel.updateHighlight(updated, in: articleID)
                            dismiss()
                        }
                    }
                }
            }
        }
    }
}

private struct MarkdownTableView: View {
    let table: MarkdownTable
    let theme: ReaderTheme

    var body: some View {
        ScrollView(.horizontal, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    ForEach(Array(table.headers.enumerated()), id: \.offset) { _, header in
                        Text(header)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(theme.foregroundColor)
                            .frame(minWidth: 120, alignment: .leading)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                    }
                }
                .background(theme.cardBackgroundColor)

                ForEach(Array(table.rows.enumerated()), id: \.offset) { rowIdx, row in
                    Divider()
                    HStack(spacing: 0) {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                            Text(cell)
                                .font(.caption)
                                .foregroundStyle(theme.foregroundColor)
                                .frame(minWidth: 120, alignment: .leading)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                        }
                    }
                    .background(rowIdx.isMultiple(of: 2) ? Color.clear : theme.cardBackgroundColor.opacity(0.35))
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }
}

private struct TypographyControlsSheet: View {
    @Environment(ReaderPreferences.self) private var prefs
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var preferences = prefs

        NavigationStack {
            Form {
                Section("Theme") {
                    Picker("Theme", selection: $preferences.theme) {
                        ForEach(ReaderTheme.allCases) { theme in
                            Text(theme.label).tag(theme)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section("Typeface") {
                    Picker("Font", selection: $preferences.fontFamily) {
                        ForEach(ReaderFontFamily.allCases) { family in
                            Text(family.label).tag(family)
                        }
                    }
                    .pickerStyle(.segmented)

                    VStack(alignment: .leading) {
                        HStack {
                            Text("Font Size")
                            Spacer()
                            Text("\(Int(preferences.fontSize)) pt")
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $preferences.fontSize, in: 14...26, step: 0.5)
                    }

                    VStack(alignment: .leading) {
                        HStack {
                            Text("Line Spacing")
                            Spacer()
                            Text("\(Int(preferences.lineSpacing)) pt")
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $preferences.lineSpacing, in: 2...14, step: 1)
                    }
                }

                Section("Developer Code Blocks") {
                    Toggle("Show Line Numbers", isOn: $preferences.showCodeLineNumbers)
                }
            }
            .navigationTitle("Reader Appearance")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
