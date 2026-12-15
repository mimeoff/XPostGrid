import SwiftUI

/// X's timeline tabs (or the creator studio tools), as Liquid Glass buttons in the toolbar.
/// X's topic tabs as glass buttons. When they do not all fit, the row scrolls (trackpad or the arrow buttons), its
/// cut-off edges fade out, the selected topic is kept in view, and a menu lists every topic.
struct TopicBar: View {
    @ObservedObject var model: ReaderModel
    @State private var scrollPosition = ScrollPosition(edge: .leading)
    @State private var canScrollBack = false
    @State private var canScrollForward = false
    @State private var offset: CGFloat = 0
    @State private var viewport: CGFloat = 0

    var body: some View {
        HStack(spacing: 6) {
            if canScrollBack || canScrollForward {
                arrow("chevron.left", enabled: canScrollBack) { scroll(by: -1) }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                // Glass within the container's spacing melts together and takes on its neighbour's tint (the blue of
                // the selected topic bled into the buttons beside it), so the buttons sit further apart than that.
                GlassEffectContainer(spacing: 0) {
                    HStack(spacing: 10) {
                        ForEach(model.shownTopics) { topic in
                            TopicButton(topic: topic) { model.selectTopic(topic.id) }
                                .id(topic.id)
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                }
                // When every topic fits, the row sits in the middle of the bar instead of at its leading edge.
                .frame(minWidth: viewport, alignment: .center)
            }
            .scrollPosition($scrollPosition)
            .onScrollGeometryChange(for: [CGFloat].self) { geometry in
                [geometry.contentOffset.x, geometry.containerSize.width, geometry.contentSize.width]
            } action: { _, value in
                offset = value[0]
                viewport = value[1]
                canScrollBack = value[0] > 1
                canScrollForward = value[0] + value[1] < value[2] - 1
            }
            .mask(edgeFade)
            .onChange(of: model.shownTopics.first(where: \.selected)?.id, initial: true) { _, id in
                guard let id else { return }
                withAnimation(.smooth) { scrollPosition.scrollTo(id: id, anchor: .center) }
            }
            if canScrollBack || canScrollForward {
                arrow("chevron.right", enabled: canScrollForward) { scroll(by: 1) }
                Menu {
                    TopicMenuItems(topics: model.shownTopics) { model.selectTopic($0) }
                } label: {
                    Image(systemName: "list.bullet")
                }
                .menuIndicator(.hidden)
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .fixedSize()
                .help(L("全部专题", "All topics"))
            }
        }
        .animation(.smooth(duration: 0.2), value: model.shownTopics)
        .animation(.smooth(duration: 0.2), value: canScrollBack || canScrollForward)
    }

    private func arrow(_ symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.caption.weight(.semibold))
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .disabled(!enabled)
        .help(symbol == "chevron.left" ? L("向左滚动专题", "Scroll topics left") : L("向右滚动专题", "Scroll topics right"))
    }

    /// Scrolls the row by most of its visible width.
    private func scroll(by direction: CGFloat) {
        withAnimation(.smooth) { scrollPosition.scrollTo(x: max(0, offset + direction * viewport * 0.8)) }
    }

    /// Fades only the edges that hide more topics.
    private var edgeFade: some View {
        HStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                .frame(width: canScrollBack ? 24 : 0)
            Rectangle()
            LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: canScrollForward ? 24 : 0)
        }
    }
}

struct TopicButton: View {
    let topic: Topic
    let action: () -> Void

    var body: some View {
        if topic.selected {
            Button(topic.label, action: action)
                .buttonStyle(.glassProminent)
                .help(topic.description ?? topic.label)
        } else {
            Button(topic.label, action: action)
                .buttonStyle(.glass)
                .help(topic.description ?? topic.label)
        }
    }
}

/// Topics to choose between in a menu, the selected one checked.
struct TopicMenuItems: View {
    let topics: [Topic]
    let select: (String) -> Void

    var body: some View {
        ForEach(topics) { topic in
            Toggle(topic.label, isOn: Binding(get: { topic.selected }, set: { _ in select(topic.id) }))
        }
    }
}
