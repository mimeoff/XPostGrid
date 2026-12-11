import SwiftUI

extension View {
    /// A control inside a card. The card opens its post on a click, and that tap gesture would otherwise also
    /// take clicks meant for buttons inside it, so these take theirs with a higher priority.
    func cardControl(enabled: Bool = true, action: @escaping () -> Void) -> some View {
        contentShape(.rect)
            .highPriorityGesture(TapGesture().onEnded(action), including: enabled ? .all : .subviews)
            .accessibilityAddTraits(.isButton)
    }
}
