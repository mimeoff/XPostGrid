import AppKit
import Combine
import SwiftUI

/// The workbench's infinite canvas: a dot grid that follows the viewport, moved by two-finger scrolling or by
/// dragging, and zoomed by pinching or by scrolling with ⌘ or ⌥ held, around the pointer.
struct CanvasSurface: NSViewRepresentable {
    let viewport: CanvasViewport

    func makeNSView(context: Context) -> CanvasSurfaceView { CanvasSurfaceView(viewport: viewport) }
    func updateNSView(_ view: CanvasSurfaceView, context: Context) {}
}

final class CanvasSurfaceView: NSView {
    private let viewport: CanvasViewport
    private var watch: AnyCancellable?
    private var lastDrag: CGPoint?

    init(viewport: CanvasViewport) {
        self.viewport = viewport
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        // Both values change together; one redraw on the next pass covers them.
        watch = viewport.objectWillChange.sink { [weak self] _ in self?.needsDisplay = true }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let size = bounds.size

        // The backdrop the app's own tabs share (see RelationsView), with its faint blue from the top.
        context.setFillColor(dark ? CGColor(red: 0.067, green: 0.071, blue: 0.082, alpha: 1)
                                  : CGColor(red: 0.941, green: 0.945, blue: 0.957, alpha: 1))
        context.fill(bounds)
        let tint = CGColor(red: 0, green: 0.48, blue: 1, alpha: dark ? 0.07 : 0.05)
        if let gradient = CGGradient(colorsSpace: nil, colors: [tint, tint.copy(alpha: 0)!] as CFArray, locations: [0, 1]) {
            context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height / 2), options: [])
        }

        drawGrid(in: context, size: size, dark: dark)
        drawOrigin(in: context, size: size, dark: dark)
    }

    /// Dots every `step` canvas units, where `step` doubles or halves so they stay 16–32 points apart on screen.
    /// Every other dot of a step stays as the step changes; the ones in between fade in as the zoom grows, so the
    /// grid never jumps.
    private func drawGrid(in context: CGContext, size: CGSize, dark: Bool) {
        let scale = viewport.scale
        var step: CGFloat = 24
        while step * scale < 16 { step *= 2 }
        while step * scale >= 32 { step /= 2 }
        let fade = min(max((step * scale - 16) / 16, 0), 1)

        let topLeft = viewport.canvasPoint(.zero, in: size)
        let bottomRight = viewport.canvasPoint(CGPoint(x: size.width, y: size.height), in: size)
        let radius: CGFloat = 1.1
        let major = CGMutablePath(), minor = CGMutablePath()
        var column = Int((topLeft.x / step).rounded(.down))
        while CGFloat(column) * step <= bottomRight.x {
            var row = Int((topLeft.y / step).rounded(.down))
            while CGFloat(row) * step <= bottomRight.y {
                let point = viewport.viewPoint(CGPoint(x: CGFloat(column) * step, y: CGFloat(row) * step), in: size)
                let dot = CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
                if column.isMultiple(of: 2) && row.isMultiple(of: 2) { major.addEllipse(in: dot) } else { minor.addEllipse(in: dot) }
                row += 1
            }
            column += 1
        }
        let ink: CGFloat = dark ? 1 : 0
        let strength: CGFloat = dark ? 0.2 : 0.22
        context.setFillColor(CGColor(gray: ink, alpha: strength))
        context.addPath(major)
        context.fillPath()
        if fade > 0.01 {
            context.setFillColor(CGColor(gray: ink, alpha: strength * fade))
            context.addPath(minor)
            context.fillPath()
        }
    }

    /// A small cross where the canvas starts, to find one's way back to it.
    private func drawOrigin(in context: CGContext, size: CGSize, dark: Bool) {
        let origin = viewport.viewPoint(.zero, in: size)
        guard bounds.insetBy(dx: -10, dy: -10).contains(origin) else { return }
        context.setStrokeColor(CGColor(red: 0, green: 0.48, blue: 1, alpha: dark ? 0.55 : 0.45))
        context.setLineWidth(1.5)
        context.setLineCap(.round)
        context.move(to: CGPoint(x: origin.x - 6, y: origin.y))
        context.addLine(to: CGPoint(x: origin.x + 6, y: origin.y))
        context.move(to: CGPoint(x: origin.x, y: origin.y - 6))
        context.addLine(to: CGPoint(x: origin.x, y: origin.y + 6))
        context.strokePath()
    }

    // MARK: Moving and zooming

    override func scrollWheel(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if !event.modifierFlags.intersection([.command, .option]).isEmpty {
            // A trackpad's deltas are points, a mouse wheel's are lines: a line zooms about a tenth.
            let amount = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY * 0.01 : event.scrollingDeltaY * 0.1
            viewport.zoom(by: exp(amount), around: point, in: bounds.size)
            return
        }
        let lines: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 10
        viewport.pan(by: CGSize(width: event.scrollingDeltaX * lines, height: event.scrollingDeltaY * lines))
    }

    override func magnify(with event: NSEvent) {
        viewport.zoom(by: 1 + event.magnification, around: convert(event.locationInWindow, from: nil), in: bounds.size)
    }

    /// A two-finger double tap goes back to 100 %.
    override func smartMagnify(with event: NSEvent) {
        viewport.actualSize()
    }

    override func mouseDown(with event: NSEvent) {
        lastDrag = convert(event.locationInWindow, from: nil)
        NSCursor.closedHand.push()
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let last = lastDrag {
            viewport.pan(by: CGSize(width: point.x - last.x, height: point.y - last.y))
        }
        lastDrag = point
    }

    override func mouseUp(with event: NSEvent) {
        lastDrag = nil
        NSCursor.pop()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }
}
