import SwiftUI

/// The workbench's inbox, down its right side: the posts sent from the timeline still waiting, in the order they
/// will be dealt onto the desk. Clicking one puts it on the desk at once; under the pointer it can also be dropped
/// unread.
struct InboxColumn: View {
    @ObservedObject var board: WorkbenchBoard
    static let width: CGFloat = 280

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "tray.full")
                    .foregroundStyle(.secondary)
                Text(L("收件箱", "Inbox"))
                    .font(.headline)
                Text("\(board.queue.count)")
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .frame(height: 20)
                    .background(Color.primary.opacity(0.07), in: .capsule)
                    .contentTransition(.numericText())
                Spacer()
            }
            .padding(.horizontal, 16)
            .frame(height: WorkbenchView.headerHeight)

            if board.queue.isEmpty {
                empty
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(Array(board.queue.enumerated()), id: \.element.id) { index, post in
                            InboxRow(post: post, next: index == 0) {
                                withAnimation(.smooth(duration: 0.3)) { board.placeNow(post.id) }
                            } discard: {
                                withAnimation(.smooth(duration: 0.25)) { board.discard(post.id) }
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 12)
                }
                .scrollIndicators(.never)
            }
        }
        .frame(width: Self.width)
        .animation(.smooth(duration: 0.25), value: board.queue.map(\.id))
    }

    private var empty: some View {
        VStack(spacing: 8) {
            Image(systemName: "checkmark.circle")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.tertiary)
            Text(L("收件箱已清空", "Inbox empty"))
                .font(.callout)
                .foregroundStyle(.secondary)
            Text(L("从时间线发到工作台的帖子会出现在这里", "Posts sent from the timeline wait here"))
                .font(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// One waiting post: a click puts it on the desk; under the pointer, a button drops it.
private struct InboxRow: View {
    let post: QueuedPost
    /// The next to be dealt onto the desk.
    let next: Bool
    let place: () -> Void
    let discard: () -> Void
    @State private var hovered = false

    var body: some View {
        QueueCard(post: post)
            .background {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(hovered ? 0.08 : 0.035))
            }
            .overlay(alignment: .leading) {
                if next {
                    Capsule().fill(.tint).frame(width: 3, height: 22).offset(x: -1)
                }
            }
            .overlay(alignment: .trailing) {
                if hovered {
                    HStack(spacing: 4) {
                        rowButton("arrow.left", L("放上桌面", "Put on the Desk"), action: place)
                        rowButton("xmark", L("不看了，移出收件箱", "Drop Unread"), action: discard)
                    }
                    .padding(.trailing, 8)
                    .transition(.opacity)
                }
            }
            .contentShape(.rect(cornerRadius: 10))
            .onTapGesture(perform: place)
            .onHover { hovered = $0 }
            .animation(.smooth(duration: 0.15), value: hovered)
            .help(next ? L("下一张会发到桌面", "Next onto the desk") : "")
    }

    private func rowButton(_ symbol: String, _ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.caption.weight(.semibold))
                .frame(width: 24, height: 24)
                .background(.regularMaterial, in: .circle)
        }
        .buttonStyle(.plain)
        .help(name)
    }
}
