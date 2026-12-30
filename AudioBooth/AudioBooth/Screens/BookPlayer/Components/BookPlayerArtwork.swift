import SwiftUI

extension BookPlayer {
  struct Artwork: View {
    @ObservedObject var model: Model
    var namespace: Namespace.ID?

    var body: some View {
      NavigationLink(
        value: model.podcastID != nil
          ? NavigationDestination.podcast(id: model.podcastID ?? model.id)
          : NavigationDestination.book(id: model.id)
      ) {
        Cover(url: model.coverURL, style: .plain)
          .matchedCover(in: namespace)
          .frame(minWidth: 200, maxWidth: 600, minHeight: 200, maxHeight: 600)
          .aspectRatio(1, contentMode: .fit)
          .shadow(color: .black.opacity(0.5), radius: 20, x: 0, y: 10)
      }
      .accessibilityLabel("Book details")
      .buttonStyle(.plain)
    }
  }

  struct ArtworkBadges: View {
    @ObservedObject var model: Model

    var body: some View {
      HStack(alignment: .top) {
        let progress = model.playbackProgress.totalProgress.formatted(.percent.precision(.fractionLength(0)))
        badge(text: Text(progress), accessibilityLabel: progress)

        Spacer()

        VStack(alignment: .trailing, spacing: 6) {
          timerOverlay
          alarmOverlay
        }
      }
    }

    @ViewBuilder
    private var timerOverlay: some View {
      switch model.timer.current {
      case .preset(let seconds), .custom(let seconds):
        let text = Duration.seconds(seconds).formatted(
          .units(
            allowed: [.hours, .minutes, .seconds],
            width: .narrow
          )
        )
        let remaining = Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds]))
        let accessibilityLabel = "Sleep timer: \(remaining) remaining"
        badge(icon: "timer", text: Text(text), accessibilityLabel: accessibilityLabel)
      case .chapters(let count):
        let label = count > 1 ? "End of \(count) chapters" : "End of chapter"
        let accessibilityLabel = "Sleep timer: \(label)"
        badge(icon: "timer", text: Text(label), accessibilityLabel: accessibilityLabel)
      case .atTime, .duration, .none:
        EmptyView()
      }
    }

    @ViewBuilder
    private var alarmOverlay: some View {
      if case .atTime(let trigger) = model.timer.current {
        badge(
          icon: "bell.fill",
          text: Text(
            timerInterval: min(Date(), trigger)...trigger,
            pauseTime: nil,
            countsDown: true,
            showsHours: true
          ),
          accessibilityLabel: "Alarm set"
        )
      }
    }

    @ViewBuilder
    private func badge(icon: String? = nil, text: Text, accessibilityLabel: String) -> some View {
      HStack(spacing: 4) {
        if let icon {
          Image(systemName: icon)
        }
        text
      }
      .font(.footnote)
      .fontWeight(.bold)
      .padding(.horizontal, 8)
      .padding(.vertical, 4)
      .background(Color.black.opacity(0.7))
      .foregroundColor(.white)
      .clipShape(.capsule)
      .padding(4)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(accessibilityLabel)
    }
  }
}

extension View {
  @ViewBuilder
  func matchedCover(in namespace: Namespace.ID?) -> some View {
    if let namespace {
      matchedGeometryEffect(id: "cover", in: namespace)
    } else {
      self
    }
  }
}
