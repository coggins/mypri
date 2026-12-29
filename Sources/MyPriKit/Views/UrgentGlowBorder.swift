import SwiftUI

/// Animated edge for rows due within a day: a bright band of `color` that
/// travels around the rounded border, over a soft glow that gently
/// breathes. With Reduce Motion on, it shows a steady glow instead.
///
/// Driven by `TimelineView` rather than an implicit animation, because
/// gradient angles don't reliably animate on macOS 13 / iOS 16.
struct UrgentGlowBorder: View {
    var color: Color
    var cornerRadius: CGFloat = 12
    /// Seconds for the band to go once around the edge.
    var period: Double = 3

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if reduceMotion {
            border(angle: .zero, breath: 0.5, moving: false)
        } else {
            TimelineView(.animation) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                let angle = Angle.degrees((t / period).truncatingRemainder(dividingBy: 1) * 360)
                // 0...1, a slow sine "breath" for the glow behind the band.
                let breath = (sin(t * 2 * .pi / (period * 0.8)) + 1) / 2
                border(angle: angle, breath: breath, moving: true)
            }
        }
    }

    private func border(angle: Angle, breath: Double, moving: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius)
        let band = AngularGradient(
            gradient: Gradient(stops: [
                .init(color: color.opacity(0.0), location: 0.00),
                .init(color: color.opacity(0.0), location: 0.55),
                .init(color: color.opacity(0.9), location: 0.80),
                .init(color: .white.opacity(0.95), location: 0.86),
                .init(color: color.opacity(0.9), location: 0.92),
                .init(color: color.opacity(0.0), location: 1.00),
            ]),
            center: .center,
            angle: angle
        )

        return ZStack {
            // Soft halo around the whole edge.
            shape
                .stroke(color.opacity(0.25 + 0.30 * breath), lineWidth: 2)
                .blur(radius: 3 + 3 * breath)

            if moving {
                // Blurred copy of the band so it glows, then the crisp band.
                shape
                    .stroke(band, lineWidth: 4)
                    .blur(radius: 5)
                shape
                    .stroke(band, lineWidth: 1.5)
            } else {
                shape.stroke(color.opacity(0.8), lineWidth: 1.5)
            }
        }
        .allowsHitTesting(false)
    }
}
