// Added for YQcontrol (2026).

import SwiftUI

/// The cross and the square on the buttons, drawn rather than taken from the system's symbols, which
/// don't sit exactly in the middle of their box.
struct Cross: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        }
    }
}

struct CrossMark: View {
    var size: CGFloat = 11
    var weight: CGFloat = 2.4
    var color = Color.white

    var body: some View {
        Cross()
            .stroke(color, style: StrokeStyle(lineWidth: weight, lineCap: .round))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

struct StopMark: View {
    var size: CGFloat = 20
    var color = Color.white

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
            .fill(color)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
