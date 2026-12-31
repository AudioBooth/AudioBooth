import Combine
import SwiftUI

struct TranscriptView: View {
  @ObservedObject var model: Model
  var bottomInset: CGFloat = 0

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  @ScaledMetric(relativeTo: .title2) private var previousLinesHeight: CGFloat = 112

  @State private var isDragging = false
  @State private var height: CGFloat = 0

  fileprivate nonisolated static let dimmedOpacity = 0.35

  private var topInset: CGFloat {
    min(previousLinesHeight, max(height - bottomInset, 0) * 0.3)
  }

  var body: some View {
    ScrollViewReader { proxy in
      scrollDetection(
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 24) {
            ForEach(model.cues) { cue in
              row(cue)
            }
          }
          .padding(.bottom, max(height - topInset, 0))
          .contentShape(.rect)
          .onTapGesture(perform: model.onBackgroundTapped)
        }
        .scrollIndicators(.hidden)
        .contentMargins(.top, topInset, for: .scrollContent)
        // Keeps the scroll view out of the safe areas, where masked rows would still receive taps
        .padding(.vertical, 1)
      )
      .mask { fadeMask }
      .onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
      .overlay(alignment: .bottomLeading) {
        if !model.isFollowing {
          followButton
        }
      }
      .onChange(of: model.currentIndex) { oldValue, newValue in
        guard let oldValue, let newValue else { return scrollToCurrent(using: proxy, animated: false) }
        scrollToCurrent(using: proxy, animated: abs(newValue - oldValue) <= 8)
      }
      .onChange(of: topInset) {
        scrollToCurrent(using: proxy, animated: false)
      }
      .onChange(of: model.isFollowing) {
        scrollToCurrent(using: proxy, animated: true)
      }
      .onAppear {
        model.onAppear()
        scrollToCurrent(using: proxy, animated: false)
      }
    }
  }

  private var followButton: some View {
    Button(action: {
      Haptics.impact(.soft)
      model.onFollowTapped()
    }) {
      Label("Follow Along", systemImage: "text.line.first.and.arrowtriangle.forward")
        .font(.subheadline.bold())
        .foregroundStyle(.white)
        .lineLimit(1)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.black.opacity(0.7), in: .capsule)
    }
    .buttonStyle(.plain)
    .padding(.trailing, 44)
    .padding(.bottom, (model.isCollapsed ? 0 : bottomInset) + 12)
  }

  private var fadeMask: some View {
    VStack(spacing: 0) {
      LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
        .frame(height: 32)
      Color.black
      LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
        .frame(height: 48)
      Color.clear
        .frame(height: model.isCollapsed ? 0 : bottomInset)
    }
  }

  @ViewBuilder
  private func scrollDetection(_ content: some View) -> some View {
    if #available(iOS 18.0, *) {
      content
        .onScrollPhaseChange { _, newPhase in
          isDragging = newPhase == .interacting
        }
        .onScrollGeometryChange(for: CGFloat.self, of: \.contentOffset.y) { oldOffset, newOffset in
          guard isDragging else { return }
          model.onUserScrolled(up: newOffset < oldOffset)
        }
    } else {
      content.simultaneousGesture(
        DragGesture(minimumDistance: 8)
          .onChanged { value in
            guard value.velocity.height != 0 else { return }
            model.onUserScrolled(up: value.velocity.height > 0)
          }
      )
    }
  }

  private func row(_ cue: TranscriptCue) -> some View {
    let distance = model.currentIndex.map { abs(cue.id - $0) } ?? 2
    let isCurrent = distance == 0

    return Button(action: {
      Haptics.impact(.soft)
      model.onCueTapped(cue)
    }) {
      cueText(cue, isCurrent: isCurrent)
        .font(.title2.bold())
        .multilineTextAlignment(.leading)
        .blur(radius: blur(for: distance))
    }
    .buttonStyle(.plain)
    .frame(maxWidth: .infinity, alignment: .leading)
    .animation(.easeInOut(duration: 0.3), value: isCurrent)
    .accessibilityAddTraits(isCurrent ? .isSelected : [])
  }

  @ViewBuilder
  private func cueText(_ cue: TranscriptCue, isCurrent: Bool) -> some View {
    if #available(iOS 18.0, *), isCurrent, !reduceMotion {
      SweepingText(cue: cue, model: model)
    } else {
      Text(cue.text)
        .foregroundStyle(.white.opacity(isCurrent ? 1 : TranscriptView.dimmedOpacity))
    }
  }

  private func blur(for distance: Int) -> CGFloat {
    guard model.isFollowing, model.currentIndex != nil, !reduceTransparency else { return 0 }

    return switch distance {
    case 0: 0
    case 1: 1
    default: 2
    }
  }

  private func scrollToCurrent(using proxy: ScrollViewProxy, animated: Bool) {
    guard model.isFollowing, let index = model.currentIndex else { return }

    guard animated, !reduceMotion else {
      proxy.scrollTo(index, anchor: .topLeading)
      return
    }

    withAnimation(.smooth(duration: 0.4)) {
      proxy.scrollTo(index, anchor: .topLeading)
    }
  }
}

extension TranscriptView {
  @Observable
  class Model: ObservableObject {
    var cues: [TranscriptCue]
    var currentIndex: Int?
    var isShown: Bool
    var isAvailable = true
    var isFollowing = true
    var isCollapsed = false
    var clock = PlaybackClock()

    init(cues: [TranscriptCue] = [], currentIndex: Int? = nil, isShown: Bool = false) {
      self.cues = cues
      self.currentIndex = currentIndex
      self.isShown = isShown
    }

    func onAppear() {}
    func onToggleTapped() {}
    func onCueTapped(_ cue: TranscriptCue) {}
    func onUserScrolled(up: Bool) {}
    func onFollowTapped() {}
    func onBackgroundTapped() {}
  }

  struct PlaybackClock {
    var time: TimeInterval = 0
    var date: Date = Date()
    var rate: Double = 0

    func time(at now: Date) -> TimeInterval {
      time + now.timeIntervalSince(date) * rate
    }
  }
}

@available(iOS 18.0, *)
private struct SweepingText: View {
  let cue: TranscriptCue
  let model: TranscriptView.Model

  var body: some View {
    let clock = model.clock

    TimelineView(.animation(minimumInterval: 1.0 / 30, paused: clock.rate == 0)) { context in
      Text(cue.text)
        .foregroundStyle(.white)
        .textRenderer(SweepRenderer(progress: cue.progress(at: clock.time(at: context.date))))
    }
  }
}

@available(iOS 18.0, *)
nonisolated private struct SweepRenderer: TextRenderer {
  var progress: Double

  private let softness = 4.0

  func draw(layout: Text.Layout, in context: inout GraphicsContext) {
    let glyphs = layout.flatMap { $0 }.flatMap { $0 }
    let revealed = progress * (Double(glyphs.count) + softness)

    for (index, glyph) in glyphs.enumerated() {
      let lit = min(max((revealed - Double(index)) / softness, 0), 1)
      var copy = context
      copy.opacity = TranscriptView.dimmedOpacity + (1 - TranscriptView.dimmedOpacity) * lit
      copy.draw(glyph)
    }
  }
}

extension TranscriptView.Model {
  static var mock: TranscriptView.Model {
    TranscriptView.Model(
      cues: [
        TranscriptCue(id: 0, start: 0, end: 4, text: "Welcome back to the show."),
        TranscriptCue(id: 1, start: 4, end: 9, text: "Today we are talking about something a little different."),
        TranscriptCue(id: 2, start: 9, end: 14, text: "It started with a question I could not shake."),
        TranscriptCue(id: 3, start: 14, end: 19, text: "Why do transcripts matter so much?"),
        TranscriptCue(id: 4, start: 19, end: 24, text: "Let us find out together."),
      ],
      currentIndex: 2,
      isShown: true
    )
  }
}

#Preview {
  TranscriptView(model: .mock)
    .padding(.horizontal, 24)
    .background(Color(white: 0.1))
}
