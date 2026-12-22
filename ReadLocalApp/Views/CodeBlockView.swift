import SwiftUI
import UIKit

struct CodeBlockView: View {
    let language: String?
    let code: String
    let showLineNumbers: Bool
    let isDarkReaderTheme: Bool

    @Environment(\.colorScheme) private var colorScheme
    @State private var copied = false

    private var useDarkCodeSurface: Bool {
        isDarkReaderTheme || colorScheme == .dark
    }

    private var surfaceColor: Color {
        useDarkCodeSurface
            ? Color(red: 0.11, green: 0.13, blue: 0.18)
            : Color(red: 0.95, green: 0.96, blue: 0.98)
    }

    private var headerColor: Color {
        useDarkCodeSurface
            ? Color(red: 0.15, green: 0.18, blue: 0.24)
            : Color(red: 0.90, green: 0.92, blue: 0.95)
    }

    var body: some View {
        let lines = code.components(separatedBy: "\n")
        let highlighted = SyntaxHighlighter.highlight(code, language: language, isDarkSurface: useDarkCodeSurface)

        VStack(alignment: .leading, spacing: 0) {
            // Header bar with language badge + Copy button
            HStack {
                Text((language ?? "code").uppercased())
                    .font(.caption2.monospaced().weight(.bold))
                    .foregroundStyle(useDarkCodeSurface ? Color.white.opacity(0.75) : Color.secondary)

                Spacer()

                Button {
                    UIPasteboard.general.string = code
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        copied = false
                    }
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(copied ? Color.green : Color.accentColor)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(headerColor)

            // Horizontally scrolling code area (zero wrapping!)
            ScrollView(.horizontal, showsIndicators: true) {
                HStack(alignment: .top, spacing: 12) {
                    if showLineNumbers {
                        VStack(alignment: .trailing, spacing: 0) {
                            ForEach(1...max(1, lines.count), id: \.self) { number in
                                Text("\(number)")
                                    .font(.system(size: 13, design: .monospaced))
                                    .foregroundStyle(Color.secondary.opacity(0.6))
                                    .lineLimit(1)
                            }
                        }
                        .padding(.trailing, 4)
                    }

                    Text(highlighted)
                        .font(.system(size: 13, design: .monospaced))
                        .fixedSize(horizontal: true, vertical: false)
                        .textSelection(.enabled)
                }
                .padding(12)
            }
            .background(surfaceColor)
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.secondary.opacity(0.22), lineWidth: 1)
        )
    }
}
