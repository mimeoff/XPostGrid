import AppKit
import SwiftUI

@main
struct XPostGridApp: App {
    @StateObject private var model = ReaderModel()
    @AppStorage("theme") private var theme: Theme = .system

    var body: some Scene {
        Window("XPostGrid", id: "main") {
            ContentView(model: model, theme: $theme)
                .frame(minWidth: 770, minHeight: 500)
                .onChange(of: theme, initial: true) { _, theme in
                    NSApp.appearance = theme.appearance
                }
        }
        .defaultSize(width: 1440, height: 790)
        .commands {
            SidebarCommands()
            CommandGroup(after: .sidebar) {
                Button(model.sidebarVisible ? L("隐藏侧边栏", "Hide Sidebar") : L("显示侧边栏", "Show Sidebar")) {
                    withAnimation(.smooth) { model.sidebarVisible.toggle() }
                }
                .keyboardShortcut("\\", modifiers: .command)
            }
            CommandMenu(L("外观", "Appearance")) {
                Picker(L("外观", "Appearance"), selection: $theme) {
                    Text(L("亮色", "Light")).tag(Theme.light)
                    Text(L("暗色", "Dark")).tag(Theme.dark)
                    Text(L("自动（跟随系统）", "Automatic (System)")).tag(Theme.system)
                }
                .pickerStyle(.inline)
            }
            CommandGroup(after: .toolbar) {
                Button(L("刷新", "Refresh"), action: model.reload)
                    .keyboardShortcut("r", modifiers: .command)
                Button(model.cardsEnabled ? L("显示 X 原网页", "Show X Website") : L("显示卡片", "Show Cards"), action: model.toggleLayout)
                    .keyboardShortcut("l", modifiers: .command)
            }
        }
    }
}
