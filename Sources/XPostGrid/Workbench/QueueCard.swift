import SwiftUI

/// One post waiting in the queue, small: the author's picture and name, when it was posted, and the first line of
/// what they wrote. As wide as the queue, one height.
struct QueueCard: View {
    static let height: CGFloat = 46

    let post: QueuedPost

    var body: some View {
        HStack(spacing: 7) {
            WorkbenchAvatar(author: post.author, size: 24)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 3) {
                    Text(post.author.name)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    if post.author.badge != .none {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.caption2)
                            .foregroundStyle(post.author.badge == .gold
                                             ? Color(red: 0.89, green: 0.69, blue: 0.2) : Color.accentColor)
                    }
                    Spacer(minLength: 6)
                    // As X shows it beside the name; an ad has "广告" in its place.
                    Text(post.promoted ? L("广告", "Ad") : post.time)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .fixedSize()
                }
                Text(post.firstLine)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 9)
        .frame(maxWidth: .infinity)
        .frame(height: Self.height)
    }
}

/// One notification waiting in the workbench's notification queue, small: what happened and the post it is about,
/// with, at its right (the edge its pile leaves showing), the kind's icon over who it is from.
struct NoticeQueueCard: View {
    let notice: XNotice
    /// Opened already: shown faded, with a tick.
    var opened = false

    var body: some View {
        HStack(spacing: 7) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(notice.line)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    if let time = notice.time {
                        Text(time, format: .relative(presentation: .named))
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
                HStack(spacing: 4) {
                    if opened {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .help(L("已读", "Read"))
                    }
                    Text(notice.excerpt)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .opacity(opened ? 0.55 : 1)
            ZStack(alignment: .bottomLeading) {
                CachedImage(url: notice.actors.first?.avatar) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Circle().fill(.quaternary)
                }
                .frame(width: 24, height: 24)
                .clipShape(.circle)
                Image(systemName: notice.symbol)
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 13, height: 13)
                    .background(notice.color, in: .circle)
                    .offset(x: -5, y: 3)
            }
        }
        .padding(.horizontal, 9)
        .frame(maxWidth: .infinity)
        .frame(height: QueueCard.height)
    }
}
