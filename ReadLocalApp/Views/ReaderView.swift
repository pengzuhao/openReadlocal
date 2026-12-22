import ReadLocalCore
import SwiftUI

struct ReaderView: View {
    @Environment(ReadLocalViewModel.self) private var viewModel
    @Environment(ReaderPreferences.self) private var prefs

    let articleID: UUID

    @State private var showTypographySheet = false
    @State private var showHighlightsSheet = false
    @State private var showExportSheet = false
    @State private var quickHighlightQuote: String?
    @State private var newTagText = ""
    @State private var progressDraft: Double = 0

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
        .sheet(isPresented: $showExportSheet) {
            if let article {
                ExportMarkdownSheetView(article: article)
            }
        }
        .onAppear {
            if let article {
                progressDraft = article.readingProgress
            }
        }
    }

    @ViewBuilder
    private func readerScrollBody(for article: Article) -> some View {
        let blocks = MarkdownBlockParser.parse(article.markdownBody)

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerSection(for: article)

                Divider()

                ForEach(blocks) { block in
                    renderBlock(block, article: article)
                }

                Divider()
                    .padding(.top, 8)

                footerControls(for: article)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 20)
            .frame(maxWidth: 740, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(prefs.theme.backgroundColor.ignoresSafeArea())
    }

    @ViewBuilder
    private func headerSection(for article: Article) -> some View {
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
            inlineMarkdownText(text)
                .font(prefs.headingFont(level: level))
                .foregroundStyle(prefs.theme.foregroundColor)
                .padding(.top, level <= 2 ? 10 : 4)
                .textSelection(.enabled)

        case .paragraph(_, let text):
            inlineMarkdownText(text)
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
                }

        case .codeBlock(_, let language, let code):
            CodeBlockView(
                language: language,
                code: code,
                showLineNumbers: prefs.showCodeLineNumbers,
                isDarkReaderTheme: prefs.theme == .midnight
            )

        case .blockquote(_, let text):
            HStack(alignment: .top, spacing: 12) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.accentColor)
                    .frame(width: 4)

                inlineMarkdownText(text)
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
            }

        case .unorderedList(_, let items):
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .top, spacing: 8) {
                        Text("•")
                            .font(prefs.bodyFont.bold())
                            .foregroundStyle(Color.accentColor)
                        inlineMarkdownText(item)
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
                        inlineMarkdownText(item)
                            .font(prefs.bodyFont)
                            .lineSpacing(prefs.lineSpacing * 0.7)
                            .foregroundStyle(prefs.theme.foregroundColor)
                            .textSelection(.enabled)
                    }
                }
            }

        case .table(_, let table):
            MarkdownTableView(table: table, theme: prefs.theme)

        case .divider:
            Divider()
                .padding(.vertical, 6)
        }
    }

    @ViewBuilder
    private func footerControls(for article: Article) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Reading Progress")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(prefs.theme.foregroundColor)
                    Spacer()
                    Text("\(Int(progressDraft * 100))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(prefs.theme.secondaryForegroundColor)
                }
                Slider(value: $progressDraft, in: 0...1, step: 0.05) { editing in
                    if !editing {
                        Task { await viewModel.updateProgress(progressDraft, for: article.id) }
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

    private func inlineMarkdownText(_ raw: String) -> Text {
        if let attributed = try? AttributedString(
            markdown: raw,
            options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            return Text(attributed)
        }
        return Text(raw)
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
