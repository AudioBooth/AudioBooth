import Combine
import Models
import SwiftUI

final class TranscriptViewModel: TranscriptView.Model {
  private static let resumeDelay: TimeInterval = 3
  private static let clockTolerance: TimeInterval = 0.25
  private static let seekTolerance: TimeInterval = 0.05

  private let mediaProgress: MediaProgress
  private let playbackRate: () -> Double
  private let onSeek: (TimeInterval) -> Void

  private var cancellables = Set<AnyCancellable>()
  private var lastScrolledAt = Date.distantPast
  private var resumeTask: Task<Void, Never>?

  init(
    cues: [TranscriptCue],
    mediaProgress: MediaProgress,
    playbackRate: @escaping () -> Double,
    onSeek: @escaping (TimeInterval) -> Void
  ) {
    self.mediaProgress = mediaProgress
    self.playbackRate = playbackRate
    self.onSeek = onSeek

    super.init(cues: cues)

    observePlayback()
    observeForeground()
  }

  func update(cues: [TranscriptCue]) {
    self.cues = cues
    updatePlayback()
  }

  override func onAppear() {
    isCollapsed = false
  }

  override func onToggleTapped() {
    isShown.toggle()
    isCollapsed = false
    resumeFollowing()
  }

  override func onCueTapped(_ cue: TranscriptCue) {
    resumeFollowing()
    currentIndex = cue.id
    onSeek(cue.start)
  }

  override func onBackgroundTapped() {
    isCollapsed = false
  }

  override func onUserScrolled(up: Bool) {
    lastScrolledAt = Date()

    if isFollowing {
      isFollowing = false
    }

    if isCollapsed == up {
      isCollapsed = !up
    }

    guard resumeTask == nil else { return }

    resumeTask = Task { [weak self] in
      while let remaining = self?.remainingDelay, remaining > 0 {
        try? await Task.sleep(for: .seconds(remaining))
        guard !Task.isCancelled else { return }
      }
      self?.resumeFollowing()
    }
  }

  override func onScrollMoved() {
    guard resumeTask != nil else { return }
    lastScrolledAt = Date()
  }

  private var remainingDelay: TimeInterval {
    Self.resumeDelay - Date().timeIntervalSince(lastScrolledAt)
  }

  private func resumeFollowing() {
    resumeTask?.cancel()
    resumeTask = nil
    updatePlayback()

    if !isFollowing {
      isFollowing = true
    }
  }

  private func observePlayback() {
    withObservationTracking {
      _ = mediaProgress.currentTime
      _ = playbackRate()
    } onChange: { [weak self] in
      RunLoop.main.perform {
        self?.updatePlayback()
        self?.observePlayback()
      }
    }
  }

  private func observeForeground() {
    NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
      .sink { [weak self] _ in
        self?.updatePlayback()
      }
      .store(in: &cancellables)
  }

  private func updatePlayback() {
    guard isShown, UIApplication.shared.applicationState != .background else { return }

    let time = mediaProgress.currentTime
    let index = cues.index(for: time + Self.seekTolerance)
    if index != currentIndex {
      currentIndex = index
    }

    let now = Date()
    let rate = playbackRate()
    if rate != clock.rate || abs(clock.time(at: now) - time) > Self.clockTolerance {
      clock = TranscriptView.PlaybackClock(time: time, date: now, rate: rate)
    }
  }
}
