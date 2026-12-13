import SwiftUI

struct MediaImage: View {
    let media: FeedPost.Media
    var maxAspect = 2.5

    var body: some View {
        Color.clear
            .aspectRatio(max(0.6, min(maxAspect, media.aspect)), contentMode: .fit)
            .overlay {
                CachedImage(url: URL(string: media.url)) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Rectangle().fill(.quaternary)
                }
            }
            .clipShape(.rect(cornerRadius: 10))
    }
}

struct PhotoGrid: View {
    let photos: [FeedPost.Media]

    var body: some View {
        switch photos.count {
        case 0:
            EmptyView()
        case 1:
            MediaImage(media: photos[0])
        default:
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 4), GridItem(.flexible(), spacing: 4)], spacing: 4) {
                ForEach(Array(photos.prefix(4).enumerated()), id: \.offset) { _, photo in
                    Color.clear
                        .aspectRatio(photos.count == 2 ? 0.8 : 1.3, contentMode: .fit)
                        .overlay {
                            CachedImage(url: URL(string: photo.url)) { image in
                                image.resizable().scaledToFill()
                            } placeholder: {
                                Rectangle().fill(.quaternary)
                            }
                        }
                        .clipped()
                }
            }
            .clipShape(.rect(cornerRadius: 10))
        }
    }
}

struct LinkPreview: View {
    let link: FeedPost.Link

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let image = link.image {
                MediaImage(media: .init(url: image, aspect: link.aspect))
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 10, topTrailingRadius: 10))
            }
            if let label = link.label {
                // An X article: its label, its title and its opening lines.
                VStack(alignment: .leading, spacing: 4) {
                    Label(label, systemImage: "doc.text")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tint)
                    Text(link.title)
                        .font(.system(size: 15, weight: .bold))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    if let excerpt = link.excerpt, !excerpt.isEmpty {
                        Text(excerpt)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
            } else {
                Text(link.title)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .padding(10)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
        .clipShape(.rect(cornerRadius: 10))
    }
}

struct QuoteView: View {
    let quote: FeedPost.Quote

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Avatar(url: quote.avatar, size: 20)
                if let author = quote.author { AuthorLine(author: author) }
            }
            if !quote.text.isEmpty {
                Text(quote.text)
                    .font(.system(size: 14))
                    .lineLimit(6)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let photo = quote.photo { MediaImage(media: photo, maxAspect: 2) }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
    }
}
