import SwiftUI

struct Sidebar: View {
    @ObservedObject var model: ReaderModel

    private var selection: Binding<Destination?> {
        Binding(get: { model.active }, set: { if let destination = $0 { model.go(destination) } })
    }

    var body: some View {
        List(selection: selection) {
            Section {
                ForEach(Destination.allCases) { destination in
                    Label(destination.title, systemImage: destination.symbol)
                        .tag(destination)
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
