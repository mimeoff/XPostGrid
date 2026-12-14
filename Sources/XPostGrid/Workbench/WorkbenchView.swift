import SwiftUI

/// The workbench, shown over X's home page from the sidebar: an infinite canvas (CanvasSurface), the queue of
/// posts sent to it along the bottom, and the canvas's zoom above the queue's corner.
struct WorkbenchView: View {
    @StateObject private var viewport = CanvasViewport()
    // Made-up posts until posts can be sent from the timeline.
    @State private var queue = QueuedPost.samples()

    var body: some View {
        ZStack(alignment: .bottom) {
            CanvasSurface(viewport: viewport)
                .ignoresSafeArea()
            VStack(alignment: .trailing, spacing: 10) {
                ZoomControls(viewport: viewport)
                QueueTray(posts: $queue)
            }
            .padding(16)
        }
    }
}

/// Zoom out, the zoom (100 % on a click), zoom in, and back to the canvas's origin.
private struct ZoomControls: View {
    @ObservedObject var viewport: CanvasViewport

    var body: some View {
        HStack(spacing: 2) {
            control("minus", help: L("缩小（⌘-）", "Zoom Out (⌘-)")) { viewport.step(in: false) }
                .keyboardShortcut("-", modifiers: .command)
                .disabled(viewport.scale <= CanvasViewport.scales.lowerBound)
            Button(action: viewport.actualSize) {
                Text("\(Int((viewport.scale * 100).rounded()))%")
                    .monospacedDigit()
                    .frame(minWidth: 44)
                    .frame(height: 28)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .keyboardShortcut("0", modifiers: .command)
            .help(L("实际大小（⌘0）", "Actual Size (⌘0)"))
            control("plus", help: L("放大（⌘=）", "Zoom In (⌘=)")) { viewport.step(in: true) }
                .keyboardShortcut("=", modifiers: .command)
                .disabled(viewport.scale >= CanvasViewport.scales.upperBound)
            Divider()
                .frame(height: 16)
                .padding(.horizontal, 4)
            control("scope", help: L("回到原点", "Back to Origin")) { viewport.home() }
        }
        .font(.callout)
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .glassEffect(.regular, in: .capsule)
    }

    private func control(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(width: 28, height: 28)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(help)
    }
}
