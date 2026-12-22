import ReadLocalCore
import SwiftUI
import UIKit

struct ExportMarkdownSheetView: View {
    @Environment(ReadLocalViewModel.self) private var viewModel
    @Environment(\.dismiss) private var dismiss

    let article: Article

    @State private var includeFrontmatter = true
    @State private var includeHighlights = true
    @State private var includeArticleBody = true
    @State private var grouping: HighlightGrouping = .byColor
    @State private var useObsidianCallouts = true
    @State private var copiedConfirmation = false
    @State private var exportFileURL: URL?
    @State private var showShareSheet = false

    private var options: MarkdownExportOptions {
        MarkdownExportOptions(
            includeFrontmatter: includeFrontmatter,
            includeHighlights: includeHighlights,
            includeArticleBody: includeArticleBody,
            highlightGrouping: grouping,
            useObsidianCallouts: useObsidianCallouts
        )
    }

    private var renderedMarkdown: String {
        viewModel.exporter.export(article: article, options: options)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Obsidian / Markdown Options") {
                    Toggle("YAML Frontmatter", isOn: $includeFrontmatter)
                    Toggle("Highlights & Notes", isOn: $includeHighlights)
                    Toggle("Full Article Body", isOn: $includeArticleBody)
                    Toggle("Obsidian Callouts", isOn: $useObsidianCallouts)

                    Picker("Highlight Grouping", selection: $grouping) {
                        Text("By Color").tag(HighlightGrouping.byColor)
                        Text("Chronological").tag(HighlightGrouping.chronological)
                    }
                }

                Section("Export Actions") {
                    Button {
                        UIPasteboard.general.string = renderedMarkdown
                        copiedConfirmation = true
                        Task {
                            try? await Task.sleep(for: .seconds(1.5))
                            copiedConfirmation = false
                        }
                    } label: {
                        Label(
                            copiedConfirmation ? "Copied Markdown to Clipboard" : "Copy Markdown",
                            systemImage: copiedConfirmation ? "checkmark.circle.fill" : "doc.on.doc"
                        )
                    }

                    Button {
                        exportToFileAndShare()
                    } label: {
                        Label("Share .md File (Obsidian / Files / AirDrop)", systemImage: "square.and.arrow.up")
                    }
                }

                Section("Preview (\(viewModel.exporter.suggestedFilename(for: article)))") {
                    ScrollView {
                        Text(renderedMarkdown)
                            .font(.system(size: 12, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .frame(minHeight: 220, maxHeight: 360)
                }
            }
            .navigationTitle("Export Markdown")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $showShareSheet) {
                if let exportFileURL {
                    ShareSheetView(activityItems: [exportFileURL])
                }
            }
        }
    }

    private func exportToFileAndShare() {
        let filename = viewModel.exporter.suggestedFilename(for: article)
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
        do {
            try renderedMarkdown.write(to: tempURL, atomically: true, encoding: .utf8)
            exportFileURL = tempURL
            showShareSheet = true
        } catch {
            viewModel.errorMessage = "Could not create export file: \(error.localizedDescription)"
        }
    }
}
