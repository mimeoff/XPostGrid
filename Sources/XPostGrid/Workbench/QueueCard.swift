import SwiftUI

/// One queued post, small: the author's picture and name, when it was posted, and the first line of what they wrote. Every card is
/// one size, so the pile lines up.
struct QueueCard: View {
    static let width: CGFloat = 220
    static let height: CGFloat = 60

    let post: QueuedPost
    /// Shows the remove button: on the card under the pointer, once it lies flat.
    let removable: Bool
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 9) {
            WorkbenchAvatar(author: post.author, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 3) {
                    Text(post.author.name)
                        .font(.callout.weight(.semibold))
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
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(width: Self.width, height: Self.height)
        .background { CardSurface() }
        .overlay(alignment: .topTrailing) {
            if removable {
                Button(action: remove) {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.bold))
                        .frame(width: 18, height: 18)
                        .background(.regularMaterial, in: .circle)
                }
                .buttonStyle(.plain)
                .offset(x: 6, y: -6)
                .help(L("移出队列", "Remove from Queue"))
                .transition(.opacity)
            }
        }
    }
}
