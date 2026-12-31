import SwiftUI

/// Use one system button for tapping, press-and-hold, cancellation and VoiceOver.
/// A scroll or interrupted long press must not synthesize a final extra step.
struct HoldRepeatButton<Label: View>: View {
    let action: () -> Void
    @ViewBuilder let label: () -> Label

    var body: some View {
        Button(action: action) {
            label()
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(GlassPressButtonStyle())
        .buttonRepeatBehavior(.enabled)
    }
}
