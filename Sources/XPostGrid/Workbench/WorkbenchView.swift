import SwiftUI

/// The home page's workbench tab, shown over X's page from the toolbar or the sidebar: an infinite canvas
/// (CanvasSurface), with its zoom in the bottom corner.
struct WorkbenchView: View {
    @StateObject private var viewport = CanvasViewport()

    var body: some View {
        CanvasSurface(viewport: viewport)
            .ignoresSafeArea()
            .overlay(alignment: .bottomTrailing) {
                ZoomControls(viewport: viewport)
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
