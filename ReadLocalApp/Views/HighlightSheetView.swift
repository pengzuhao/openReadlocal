import ReadLocalCore
import SwiftUI

struct HighlightSheetView: View {
    @Environment(ReadLocalViewModel.self) private var viewModel
    @Environment(\.dismiss) private var dismiss

    let article: Article
    let prefilledQuote: String?

    @State private var quoteText: String = ""
    @State private var noteText: String = ""
    @State private var sectionHeading: String = ""
    @State private var selectedColor: HighlightColor = .yellow
    @State private var editingHighlightID: UUID?

    private var currentArticle: Article {
        viewModel.article(id: article.id) ?? article
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(editingHighlightID == nil ? "New Highlight & Note" : "Edit Highlight") {
                    TextField("Quoted passage", text: $quoteText, axis: .vertical)
                        .lineLimit(3...6)

                    TextField("Attached note (optional)", text: $noteText, axis: .vertical)
                        .lineLimit(2...5)

                    TextField("Section heading (optional)", text: $sectionHeading)

                    HStack {
                        Text("Color")
                        Spacer()
                        ForEach(HighlightColor.allCases) { color in
                            Button {
                                selectedColor = color
                            } label: {
                                Circle()
                                    .fill(swiftUIColor(for: color))
                                    .frame(width: 24, height: 24)
                                    .overlay(
                                        Circle()
                                            .stroke(Color.primary, lineWidth: selectedColor == color ? 2.5 : 0)
                                    )
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(color.displayName)
                        }
                    }

                    HStack {
                        Button(editingHighlightID == nil ? "Save Highlight" : "Update Highlight") {
                            saveHighlight()
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(quoteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        if editingHighlightID != nil {
                            Button("Cancel Edit") {
                                resetForm()
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }

                Section("Saved Highlights (\(currentArticle.highlights.count))") {
                    if currentArticle.highlights.isEmpty {
                        Text("Long-press any paragraph in the reader or paste a passage above to save your first highlight.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(currentArticle.highlights) { highlight in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(swiftUIColor(for: highlight.color))
                                        .frame(width: 10, height: 10)
                                    Text(highlight.color.displayName)
                                        .font(.caption.weight(.semibold))
                                    if let section = highlight.sectionHeading {
                                        Text("· \(section)")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Button("Edit") {
                                        editingHighlightID = highlight.id
                                        quoteText = highlight.quote
                                        noteText = highlight.note ?? ""
                                        sectionHeading = highlight.sectionHeading ?? ""
                                        selectedColor = highlight.color
                                    }
                                    .font(.caption)
                                }

                                Text("“\(highlight.quote)”")
                                    .font(.subheadline)
                                    .padding(8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(swiftUIColor(for: highlight.color).opacity(0.16))
                                    .clipShape(RoundedRectangle(cornerRadius: 6))

                                if let note = highlight.note {
                                    Text(note)
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 4)
                            .swipeActions {
                                Button(role: .destructive) {
                                    Task {
                                        await viewModel.deleteHighlight(id: highlight.id, from: currentArticle.id)
                                    }
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                        }
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Highlights & Notes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                if let prefilledQuote, quoteText.isEmpty {
                    quoteText = prefilledQuote
                }
            }
        }
    }

    private func saveHighlight() {
        let trimmedQuote = quoteText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuote.isEmpty else { return }

        if let editingID = editingHighlightID,
           var existing = currentArticle.highlights.first(where: { $0.id == editingID }) {
            existing.quote = trimmedQuote
            existing.note = noteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : noteText.trimmingCharacters(in: .whitespacesAndNewlines)
            existing.sectionHeading = sectionHeading.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : sectionHeading.trimmingCharacters(in: .whitespacesAndNewlines)
            existing.color = selectedColor
            Task {
                await viewModel.updateHighlight(existing, in: currentArticle.id)
                resetForm()
            }
        } else {
            let created = Highlight(
                quote: trimmedQuote,
                note: noteText,
                color: selectedColor,
                sectionHeading: sectionHeading
            )
            Task {
                await viewModel.addHighlight(created, to: currentArticle.id)
                resetForm()
            }
        }
    }

    private func resetForm() {
        editingHighlightID = nil
        quoteText = ""
        noteText = ""
        sectionHeading = ""
        selectedColor = .yellow
    }

    private func swiftUIColor(for color: HighlightColor) -> Color {
        switch color {
        case .yellow: return .yellow
        case .green: return .green
        case .blue: return .blue
        case .pink: return .pink
        case .purple: return .purple
        }
    }
}
