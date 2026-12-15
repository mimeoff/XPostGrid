import AppKit
import SwiftUI
import Translation
import WebKit

struct WebView: NSViewRepresentable {
    let webView: WKWebView

    func makeNSView(context: Context) -> WKWebView { webView }
    func updateNSView(_ view: WKWebView, context: Context) {}
}

struct ContentView: View {
    @ObservedObject var model: ReaderModel
    @Binding var theme: Theme
    @State private var detailWidth: CGFloat = 1200
    @State private var detailHeight: CGFloat = 900

    /// The topic bar gets what the detail column has left after the title and the trailing buttons.
    private var topicBarWidth: CGFloat {
        // With the sidebar hidden its toggle moves into this toolbar too.
        min(max(detailWidth - (model.sidebarVisible ? 550 : 630), 240), 1400)
    }

    private var columnVisibility: Binding<NavigationSplitViewVisibility> {
        Binding(get: { model.sidebarVisible ? .all : .detailOnly },
                set: { model.sidebarVisible = $0 != .detailOnly })
    }

    /// The most a post or reply sheet may take: the window, less a margin.
    private var sheetSize: CGSize { CGSize(width: detailWidth - 80, height: detailHeight - 40) }

    var body: some View {
        NavigationSplitView(columnVisibility: columnVisibility) {
            Sidebar(model: model)
                .navigationSplitViewColumnWidth(min: 170, ideal: 200, max: 260)
        } detail: {
            ZStack {
                // While X's composer or a menu is open the (then transparent) page goes over the native cards.
                WebView(webView: model.webView)
                    .zIndex(model.feed.overlay ? 1 : 0)
                if model.nativeCards && model.cardsEnabled && (model.feed.visible || model.startingUp) {
                    NativeFeedView(model: model)
                        .transition(.opacity)
                        .zIndex(model.feed.overlay ? 0 : 1)
                }
                if model.relationsShown {
                    RelationsView(model: model, store: model.relations)
                        .transition(.opacity)
                        .zIndex(model.feed.overlay ? 0 : 2)
                }
                if model.repliesShown {
                    ReplyAnalysisView(model: model, log: model.replyLog)
                        .transition(.opacity)
                        .zIndex(model.feed.overlay ? 0 : 2)
                }
                if model.workbenchShown {
                    WorkbenchView(board: model.workbench, model: model, needsMore: model.workbenchNeedsMore)
                        .transition(.opacity)
                        .zIndex(model.feed.overlay ? 0 : 2)
                }
            }
            // Not over the workbench, whose notification queue shows them.
            .overlay(alignment: .bottomTrailing) {
                if !model.workbenchShown {
                    NoticeStack(center: model.notices, open: model.openNotice, reply: model.replyToNotice)
                }
            }
            .coordinateSpace(.named("detail"))
            .animation(.smooth(duration: 0.2), value: model.nativeCards && (model.feed.visible || model.startingUp))
            .animation(.smooth(duration: 0.2), value: model.nativeTab)
                .onGeometryChange(for: CGSize.self) { $0.size } action: {
                    detailWidth = $0.width
                    detailHeight = $0.height
                }
                .navigationTitle(model.workbenchShown ? L("流", "Stream") : "XPostGrid")
                .navigationSubtitle(model.status)
                .toolbar { if model.workbenchShown { workbenchToolbar } else { toolbar } }
                // On the workbench the toolbar lies on its dotted ground.
                .toolbarBackgroundVisibility(model.workbenchShown ? .hidden : .automatic, for: .windowToolbar)
                // Only the native cards scroll in the app, so the web views always keep the toolbar; the workbench
                // has its own bar along the top in its place.
                .toolbarVisibility(model.toolbarHidden && model.nativeCards && model.cardsEnabled && model.nativeTab == nil
                                       ? .hidden : .visible,
                                   for: .windowToolbar)
        }
        .sheet(item: $model.post) { request in
            switch request.page {
            case .fresh:
                FreshPostSheet(request: request, maxSize: sheetSize, onFailure: model.postFailed) { model.post = nil }
            case .post, .reply:
                PostSheet(request: request, page: request.reply ? model.replyPage : model.postPage, maxSize: sheetSize,
                          onFailure: model.postFailed) { model.post = nil }
            }
        }
        // Offers the system download of a translation language pack the first time one is needed.
        .translationTask(model.translationDownload) { [model] session in
            let installed: Bool
            do {
                try await session.prepareTranslation()
                installed = true
            } catch {
                installed = false
            }
            await model.translationDownloadFinished(installed: installed)
        }
    }

    /// The workbench's toolbar: besides the sidebar's toggle and its title, what the posts seen add up to.
    @ToolbarContentBuilder
    private var workbenchToolbar: some ToolbarContent {
        // Two groups, each its own glass: what was seen, and how it was received.
        ToolbarItem(placement: .primaryAction) {
            WorkbenchToolbarSummary(board: model.workbench, part: .seen)
        }
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItem(placement: .primaryAction) {
            WorkbenchToolbarSummary(board: model.workbench, part: .interactions)
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if model.canGoBack {
            ToolbarItem(placement: .navigation) {
                Button(action: model.goBack) {
                    Label(L("返回", "Back"), systemImage: "chevron.left")
                }
                .keyboardShortcut("[", modifiers: .command)
                .help(model.backToStudio ? L("返回创作者工作室（⌘[）", "Back to Creator Studio (⌘[)")
                                         : L("返回（⌘[）", "Back (⌘[)"))
            }
        }
        if !model.shownTopics.isEmpty {
            // The topic buttons carry their own glass, so the toolbar's shared capsule is left off.
            ToolbarItem(placement: .principal) {
                TopicBar(model: model)
                    .frame(width: topicBarWidth)
            }
            .sharedBackgroundVisibility(.hidden)
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button(action: model.signIn) {
                Label(L("登录 X", "Sign in to X"), systemImage: "person.crop.circle.badge.plus")
            }
            .help(L("登录 X", "Sign in to X"))
            Button(action: model.reload) {
                Label(L("刷新", "Refresh"), systemImage: "arrow.clockwise")
            }
            .help(L("刷新（⌘R）", "Refresh (⌘R)"))
            Button {
                model.nativeCards.toggle()
            } label: {
                Label(model.nativeCards ? L("网页卡片", "Web Cards") : L("原生卡片", "Native Cards"),
                      systemImage: model.nativeCards ? "globe" : "square.stack")
            }
            .help(model.nativeCards ? L("改用网页绘制的卡片", "Use cards drawn by the web page") : L("改用原生液态玻璃卡片", "Use native Liquid Glass cards"))
            Button(action: model.toggleLayout) {
                Label(model.cardsEnabled ? L("原网页", "X Website") : L("卡片", "Cards"),
                      systemImage: model.cardsEnabled ? "doc.richtext" : "square.grid.2x2")
            }
            .help(model.cardsEnabled ? L("显示 X 原网页", "Show the X website") : L("显示卡片", "Show cards"))
        }
        ToolbarItem(placement: .primaryAction) {
            Picker(L("外观", "Appearance"), selection: $theme) {
                Image(systemName: "sun.max").help(L("亮色模式", "Light")).tag(Theme.light)
                Image(systemName: "moon").help(L("暗色模式", "Dark")).tag(Theme.dark)
                Image(systemName: "circle.lefthalf.filled").help(L("自动（跟随系统）", "Automatic (System)")).tag(Theme.system)
            }
            .pickerStyle(.segmented)
            .help(L("界面外观", "Appearance"))
        }
    }
}
