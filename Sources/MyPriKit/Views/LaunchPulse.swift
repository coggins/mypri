import SwiftUI

/// One-time "hello" pulse around every row that's on screen when the list
/// first appears at launch.
///
/// The launch window opens when the first row appears and stays open
/// briefly, so all the rows shown at startup pulse together, while rows
/// that appear later (scrolled into view, newly added, re-shown after
/// navigating back) don't.
enum LaunchPulse {
    static let window: TimeInterval = 1.0
    static let duration: Double = 1.2

    private static var startedAt: Date?

    static func shouldPulse(now: Date = Date()) -> Bool {
        if startedAt == nil { startedAt = now }
        return now.timeIntervalSince(startedAt!) < window
    }
}

/// Draws the pulse for a given progress (0…1). Animatable, so a single
/// `withAnimation` from 0 to 1 drives the whole fade-in / ripple / fade-out.
private struct PulseRing: ViewModifier, Animatable {
    var progress: Double
    var cornerRadius: CGFloat
    var reduceMotion: Bool

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        // Quick rise, slower fall: peaks at about 25% of the way through.
        let p = min(max(progress, 0), 1)
        let intensity = p < 0.25 ? p / 0.25 : max(0, 1 - (p - 0.25) / 0.75)
        let spread: CGFloat = reduceMotion ? 0 : CGFloat(p) * 7
        let shape = RoundedRectangle(cornerRadius: cornerRadius + spread)

        return content.overlay {
            if p > 0 && p < 1 {
                ZStack {
                    shape
                        .stroke(Color.mpElectricBlue.opacity(0.7 * intensity), lineWidth: 5)
                        .blur(radius: 6 + 4 * CGFloat(p))
                    shape
                        .stroke(Color.mpElectricBlue.opacity(intensity), lineWidth: 1.5)
                }
                .padding(-spread)
                .allowsHitTesting(false)
            }
        }
    }
}

private struct LaunchPulseModifier: ViewModifier {
    var cornerRadius: CGFloat
    @State private var progress: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .modifier(PulseRing(progress: progress, cornerRadius: cornerRadius, reduceMotion: reduceMotion))
            .onAppear {
                guard progress == 0, LaunchPulse.shouldPulse() else { return }
                withAnimation(.easeOut(duration: LaunchPulse.duration)) {
                    progress = 1
                }
            }
    }
}

extension View {
    /// Pulses an electric-blue ring around this view once, if it appears
    /// while the app is starting up.
    func launchPulse(cornerRadius: CGFloat = 12) -> some View {
        modifier(LaunchPulseModifier(cornerRadius: cornerRadius))
    }
}
