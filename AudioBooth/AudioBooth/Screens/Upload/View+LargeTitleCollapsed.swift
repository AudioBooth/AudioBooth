import SwiftUI

extension View {
  /// Sets `isCollapsed` to `true` when the navigation bar's large title has collapsed into the bar.
  ///
  /// Used on Home to hide the Upload toolbar button when the greeting moves up next to the toolbar buttons.
  /// While the large title collapses, the navigation bar shrinks by the same amount the content scrolls, so
  /// `contentOffset.y + contentInsets.top` stays at zero until the title is fully in the bar and only grows
  /// after that. Pulling down to refresh makes it negative, so it doesn't count.
  /// On iOS 17 the value stays `false`, so the button is always shown.
  func trackLargeTitleCollapsed(_ isCollapsed: Binding<Bool>) -> some View {
    modifier(LargeTitleCollapsedModifier(isCollapsed: isCollapsed))
  }
}

private struct LargeTitleCollapsedModifier: ViewModifier {
  @Binding var isCollapsed: Bool

  func body(content: Content) -> some View {
    if #available(iOS 18.0, *) {
      content
        .onScrollGeometryChange(for: Bool.self) { geometry in
          // Half a point absorbs rounding while the page is at rest.
          geometry.contentOffset.y + geometry.contentInsets.top > 0.5
        } action: { _, collapsed in
          withAnimation(.easeInOut(duration: 0.2)) {
            isCollapsed = collapsed
          }
        }
    } else {
      content
    }
  }
}
