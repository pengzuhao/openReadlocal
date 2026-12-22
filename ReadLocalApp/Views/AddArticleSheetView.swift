import ReadLocalCore
import SwiftUI

struct AddArticleSheetView: View {
    @Environment(ReadLocalViewModel.self) private var viewModel
    @Environment(\.dismiss) private var dismiss

    enum Mode: String, CaseIterable {
        case webURL = "Web URL"
        case rawHTML = "Paste HTML"
    }

    @State private var mode: Mode = .webURL
    @State private var urlText = ""
    @State private var rawHTMLText = ""
    @State private var titleOverride = ""
    @State private var tagsText = ""
    @State private var isSaving = false
    @State private var inlineError: String?

    private var parsedTags: [String] {
        tagsText.split(separator: ",").map { String($0) }
    }

    var body: some View {
        NavigationStack {
            Form {
                Picker("Import Mode", selection: $mode) {
                    ForEach(Mode.allCases, id: \.self) { m in
                        Text(m.rawValue).tag(m)
                    }
                }
                .pickerStyle(.segmented)

                if mode == .webURL {
                    Section("Fetch & Extract Web Article") {
                        TextField("https://example.com/article", text: $urlText)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                } else {
                    Section("Offline HTML Extraction") {
                        TextField("Title override (optional)", text: $titleOverride)
                        TextField("Source URL (optional)", text: $urlText)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        TextEditor(text: $rawHTMLText)
                            .font(.system(size: 12, design: .monospaced))
                            .frame(minHeight: 160)
                    }
                }

                Section("Tags") {
                    TextField("swift, architecture (comma-separated)", text: $tagsText)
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
            .navigationTitle("Add Article")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        save()
                    } label: {
                        if isSaving {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Text("Save")
                        }
                    }
                    .disabled(isSaving || (mode == .webURL
                        ? urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        : rawHTMLText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
                }
            }
        }
    }

    private func save() {
        inlineError = nil
        isSaving = true
        Task {
            defer { isSaving = false }
            let ok: Bool
            if mode == .webURL {
                ok = await viewModel.saveFromURL(urlText, tags: parsedTags)
            } else {
                ok = await viewModel.saveFromRawHTML(
                    rawHTMLText,
                    titleOverride: titleOverride,
                    sourceURLString: urlText,
                    tags: parsedTags
                )
            }
            if ok {
                dismiss()
            } else {
                inlineError = viewModel.errorMessage ?? "Could not save article."
                viewModel.errorMessage = nil
            }
        }
    }
}
