import SwiftUI

struct BookPlayerControlBar: View {
  @ObservedObject var model: BookPlayer.Model
  @ObservedObject private var preferences = UserPreferences.shared

  var body: some View {
    let bar = HStack(alignment: .bottom, spacing: 0) {
      ForEach(preferences.playerControls) { control in
        controlButton(for: control)
      }
    }
    .foregroundColor(.white.opacity(0.7))
    .lineLimit(1)

    return Group {
      if #available(iOS 26.0, *) {
        bar.padding(6).glassEffect(.regular, in: .capsule)
      } else {
        bar.padding(6).background(.ultraThinMaterial, in: .capsule)
      }
    }
    .padding(.vertical, 12)
    .buttonStyle(.borderless)
    .opacity(model.isLocked ? 0 : 1)
  }

  @ViewBuilder
  private func controlButton(for control: PlayerControl) -> some View {
    switch control {
    case .speed:
      BookPlayer.ControlButton(control: control) {
        model.speed.isPresented = true
      } icon: {
        Text(verbatim: "\(model.speed.value.formatted(.number.precision(.fractionLength(0...2))))×")
          .font(.system(size: 16, weight: .medium))
          .fixedSize()
      }

    case .timer:
      let isActive: Bool = {
        if case .none = model.timer.current { return false }
        return true
      }()
      BookPlayer.ControlButton(control: control) { model.timer.isPresented = true }
        .foregroundStyle(isActive ? Color.accentColor : Color.white.opacity(0.7))

    case .bookmarks:
      if model.bookmarks != nil {
        BookPlayer.ControlButton(control: control, action: model.onBookmarksTapped)
      }

    case .history:
      if model.history != nil {
        BookPlayer.ControlButton(control: control, action: model.onHistoryTapped)
      }

    case .volume:
      BookPlayer.ControlButton(control: control) { model.volume.isPresented = true }

    case .equalizer:
      BookPlayer.ControlButton(control: control) { model.equalizer.isPresented = true }

    case .lock:
      BookPlayer.ControlButton(control: control, action: model.onLockTapped)

    case .pageMatch:
      if model.supportsPageMatch {
        BookPlayer.ControlButton(control: control, action: model.onPageMatchTapped)
      }

    case .ebook:
      if model.hasEbook {
        BookPlayer.ControlButton(control: control, action: model.onReadTapped)
      }
    }
  }
}

extension BookPlayer {
  struct ControlButton<Icon: View>: View {
    @ObservedObject private var preferences = UserPreferences.shared

    let control: PlayerControl
    let action: () -> Void
    let icon: Icon

    init(control: PlayerControl, action: @escaping () -> Void, @ViewBuilder icon: () -> Icon) {
      self.control = control
      self.action = action
      self.icon = icon()
    }

    init(control: PlayerControl, action: @escaping () -> Void) where Icon == Image {
      self.init(control: control, action: action) {
        Image(systemName: control.systemImage)
      }
    }

    var body: some View {
      Button {
        Haptics.impact(.soft)
        action()
      } label: {
        VStack(spacing: 6) {
          icon
            .font(.system(size: 20))
            .frame(height: 20)
          if !preferences.hidePlayerControlLabels {
            Text(control.displayName)
              .font(.caption2)
          }
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .contentShape(.rect)
      }
    }
  }
}
