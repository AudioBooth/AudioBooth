import SwiftUI

struct TVCardLabel: View {
  let title: String
  let subtitle: String?
  let width: CGFloat

  @Environment(\.isFocused) private var isFocused

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Marquee(isAnimating: isFocused) {
        Text(title)
          .font(.callout.weight(.medium))
      }

      if let subtitle {
        Text(subtitle)
          .font(.caption2)
          .lineLimit(1)
      }
    }
    .foregroundStyle(isFocused ? .primary : .secondary)
    .frame(width: width, alignment: .leading)
  }
}
