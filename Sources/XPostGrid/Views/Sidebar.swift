import SwiftUI

struct Sidebar: View {
    @ObservedObject var model: ReaderModel

    /// X's own navigation once the page has read it, else the built-in list.
    private var items: [NavItem] { model.navItems.isEmpty ? NavItem.fallback : model.navItems }

    /// The row of the page shown: the longest match, so "/i/chat/123" selects chat and the profile does not swallow
    /// other items.
    private var pageSelection: String? {
        guard let path = model.currentPath else { return nil }
        return items.filter { $0.contains(path) }.max { $0.path.count < $1.path.count }?.id
    }

    /// The list's selection follows the page shown, and only a selection that differs from it opens a page: one
    /// that merely follows the page, taken for a click, sent X back and forth between pages.
    @State private var selection: String?

    var body: some View {
        List(selection: $selection) {
            Section {
                ForEach(items) { item in
                    Label(item.label, systemImage: item.symbol)
                        .badge(item.badge.isEmpty ? nil : Text(item.badge))
                        .tag(item.id)
                }
            }
            if !model.moreItems.isEmpty {
                Section(L("更多", "More")) {
                    ForEach(model.moreItems, id: \.self) { label in
                        Button { model.selectMore(label) } label: {
                            Label(label, systemImage: moreSymbol(label))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .help(label)
                    }
                }
            }
        }
        .onAppear { selection = pageSelection }
        .onChange(of: pageSelection) { selection = pageSelection }
        .onChange(of: selection) {
            guard let selection, selection != pageSelection,
                  let item = items.first(where: { $0.id == selection }) else { return }
            model.open(item)
        }
        .safeAreaInset(edge: .bottom) {
            Button(action: model.compose) {
                Label(L("发帖", "Post"), systemImage: "square.and.pencil")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .padding(12)
        }
    }

    private func moreSymbol(_ label: String) -> String {
        let matches: [(String, String)] = [
            ("设置|設置|設定|隐私|隱私|settings|privacy", "gearshape"),
            ("认证|認證|订阅|訂閱|premium|verified|subscriptions", "checkmark.seal"),
            ("变现|變現|收益|moneti[sz]|earnings", "dollarsign.circle"),
            ("分析|创作者|創作者|analytics|creator", "chart.bar"),
            ("显示|顯示|外观|外觀|display|appearance", "display"),
            ("帮助|幫助|支援|help|support", "questionmark.circle")
        ]
        return matches.first { label.range(of: $0.0, options: [.regularExpression, .caseInsensitive]) != nil }?.1
            ?? "ellipsis.circle"
    }
}
