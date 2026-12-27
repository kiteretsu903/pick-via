import SwiftUI

/// The tip is the layout origin. Only the target positions mirror in RTL.
package struct GuidePointer: View {
  let scale: CGFloat

  package init(scale: CGFloat) {
    self.scale = scale
  }

  package var body: some View {
    let arrow = Path { path in
      path.move(to: .zero)
      for (x, y) in [(0.0, 18.0), (4.8, 13.6), (8.5, 21.5), (12.5, 19.6), (8.8, 12.0), (15.3, 12.0)] {
        path.addLine(to: CGPoint(x: x, y: y))
      }
      path.closeSubpath()
    }
    arrow.fill(.black)
      .overlay(arrow.stroke(.white, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round)))
      .frame(width: 16, height: 22)
      .shadow(color: .black.opacity(0.34), radius: 1.4, y: 1.6)
      .scaleEffect(scale, anchor: .topLeading)
      .frame(width: 0, height: 0, alignment: .topLeading)
      .environment(\.layoutDirection, .leftToRight)
  }
}
