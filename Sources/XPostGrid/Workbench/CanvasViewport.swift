import AppKit
import Combine

/// Which part of the workbench's infinite canvas is in view: the canvas point at the view's centre and the scale.
/// Kept between launches, so the canvas opens where it was left.
@MainActor
final class CanvasViewport: ObservableObject {
    static let scales: ClosedRange<CGFloat> = 0.1...8

    /// The canvas point (in canvas units) at the middle of the view: resizing the window keeps it in the middle.
    @Published private(set) var center: CGPoint
    @Published private(set) var scale: CGFloat

    private var animation: Timer?
    private static let defaultsKey = "workbenchViewport"

    init() {
        let saved = UserDefaults.standard.array(forKey: Self.defaultsKey) as? [Double] ?? []
        if saved.count == 3, saved.allSatisfy(\.isFinite) {
            center = CGPoint(x: saved[0], y: saved[1])
            scale = Self.clamp(CGFloat(saved[2]))
        } else {
            center = .zero
            scale = 1
        }
    }

    // MARK: Between canvas and view points

    func viewPoint(_ point: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(x: (point.x - center.x) * scale + size.width / 2, y: (point.y - center.y) * scale + size.height / 2)
    }

    func canvasPoint(_ point: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(x: center.x + (point.x - size.width / 2) / scale, y: center.y + (point.y - size.height / 2) / scale)
    }

    // MARK: Moving

    /// Moves the canvas with the fingers or the pointer, by a distance in view points.
    func pan(by delta: CGSize) {
        stopAnimation()
        center = CGPoint(x: center.x - delta.width / scale, y: center.y - delta.height / scale)
        save()
    }

    /// Zooms by a factor, keeping the canvas point under `anchor` (a view point) where it is.
    func zoom(by factor: CGFloat, around anchor: CGPoint, in size: CGSize) {
        stopAnimation()
        set(scale: scale * factor, around: anchor, in: size)
        save()
    }

    /// Zooms in or out a step (the toolbar buttons and ⌘= / ⌘-), around the middle of the view.
    func step(in zoomIn: Bool) {
        let levels: [CGFloat] = [0.1, 0.25, 0.5, 0.75, 1, 1.5, 2, 3, 4, 6, 8]
        let target = zoomIn ? levels.first { $0 > scale * 1.001 } : levels.last { $0 < scale * 0.999 }
        animate(to: center, scale: target ?? scale)
    }

    /// Back to 100 %, keeping the middle of the view.
    func actualSize() { animate(to: center, scale: 1) }

    /// Back to the canvas's origin at 100 %.
    func home() { animate(to: .zero, scale: 1) }

    private func set(scale newScale: CGFloat, around anchor: CGPoint, in size: CGSize) {
        let clamped = Self.clamp(newScale)
        let fixed = canvasPoint(anchor, in: size)
        scale = clamped
        center = CGPoint(x: fixed.x - (anchor.x - size.width / 2) / clamped,
                         y: fixed.y - (anchor.y - size.height / 2) / clamped)
    }

    /// Moves to a centre and scale over a fifth of a second, easing out; zooming in its logarithm so it looks even.
    private func animate(to target: CGPoint, scale targetScale: CGFloat) {
        stopAnimation()
        let startCenter = center, startScale = scale
        let endScale = Self.clamp(targetScale)
        let started = CACurrentMediaTime(), duration = 0.2
        animation = Timer.scheduledTimer(withTimeInterval: 1.0 / 120, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { return timer.invalidate() }
                let t = min(1, (CACurrentMediaTime() - started) / duration)
                let eased = CGFloat(1 - pow(1 - t, 3))
                self.scale = startScale * pow(endScale / startScale, eased)
                self.center = CGPoint(x: startCenter.x + (target.x - startCenter.x) * eased,
                                      y: startCenter.y + (target.y - startCenter.y) * eased)
                if t >= 1 {
                    self.stopAnimation()
                    self.save()
                }
            }
        }
    }

    private func stopAnimation() {
        animation?.invalidate()
        animation = nil
    }

    private func save() {
        UserDefaults.standard.set([Double(center.x), Double(center.y), Double(scale)], forKey: Self.defaultsKey)
    }

    private static func clamp(_ value: CGFloat) -> CGFloat {
        min(max(value, scales.lowerBound), scales.upperBound)
    }
}
