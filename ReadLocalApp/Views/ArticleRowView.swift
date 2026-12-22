import ReadLocalCore
import SwiftUI

struct ArticleRowView: View {
    let article: Article

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 6) {
                Text(article.title)
                    .font(.headline)
                    .lineLimit(2)
                Spacer(minLength: 4)
                if article.isFavorite {
                    Image(systemName: "star.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            if !article.excerpt.isEmpty {
                Text(article.excerpt)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            HStack(spacing: 10) {
                if let host = article.domainHost {
                    Text(host)
                        .lineLimit(1)
                } else if let author = article.author {
                    Text(author)
                        .lineLimit(1)
                }

                Text("•")
                Text("\(article.readingTimeMinutes) min")

                if !article.codeBlocks.isEmpty {
                    Label("\(article.codeBlocks.count)", systemImage: "chevron.left.forwardslash.chevron.right")
                }

                if !article.highlights.isEmpty {
                    Label("\(article.highlights.count)", systemImage: "highlighter")
                        .foregroundStyle(.orange)
                }

                Spacer()

                if article.readingProgress > 0 {
                    Text("\(Int(article.readingProgress * 100))%")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            if !article.tags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(article.tags.prefix(5), id: \.self) { tag in
                            Text("#\(tag)")
                                .font(.caption2.weight(.medium))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color(.tertiarySystemFill))
                                .clipShape(Capsule())
                        }
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }
}
