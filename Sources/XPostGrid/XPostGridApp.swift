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
                Button(model.sidebarVisible ? "隐藏侧边栏" : "显示侧边栏") {
                    withAnimation(.smooth) { model.sidebarVisible.toggle() }
                }
                .keyboardShortcut("\\", modifiers: .command)
            }
            CommandMenu("外观") {
                Picker("外观", selection: $theme) {
                    Text("亮色").tag(Theme.light)
                    Text("暗色").tag(Theme.dark)
                    Text("自动（跟随系统）").tag(Theme.system)
                }
                .pickerStyle(.inline)
            }
            CommandGroup(after: .toolbar) {
                Button("刷新", action: model.reload)
                    .keyboardShortcut("r", modifiers: .command)
                Button(model.cardsEnabled ? "显示 X 原网页" : "显示卡片", action: model.toggleLayout)
                    .keyboardShortcut("l", modifiers: .command)
            }
        }
    }
}
