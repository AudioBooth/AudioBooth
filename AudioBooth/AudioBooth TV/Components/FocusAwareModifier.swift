import SwiftUI

struct PrimaryWhenFocusedModifier: ViewModifier {
  @Environment(\.isFocused) var isFocused

  func body(content: Content) -> some View {
    content.foregroundStyle(isFocused ? .primary : .secondary)
  }
}

extension View {
  func primaryWhenFocused() -> some View {
    modifier(PrimaryWhenFocusedModifier())
  }
}
