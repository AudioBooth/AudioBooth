import Combine
import Models
import SwiftUI

final class TranscriptViewModel: TranscriptView.Model {
  private static let clockTolerance: TimeInterval = 0.25
  private static let seekTolerance: TimeInterval = 0.05

  private let mediaProgress: MediaProgress
  private let trackOffsets: () -> [TimeInterval]
  private let playbackRate: () -> Double
  private let onSeek: (TimeInterval) -> Void

  private var cancellables = Set<AnyCancellable>()
  private var currentTrack: Range<TimeInterval>?

  init(
    cues: [TranscriptCue],
    mediaProgress: MediaProgress,
    trackOffsets: @escaping () -> [TimeInterval],
    playbackRate: @escaping () -> Double,
    onSeek: @escaping (TimeInterval) -> Void
  ) {
    self.mediaProgress = mediaProgress
    self.trackOffsets = trackOffsets
    self.playbackRate = playbackRate
    self.onSeek = onSeek

    super.init(cues: cues)

    updatePlayback()
    observePlayback()
    observeForeground()
  }

  func update(cues: [TranscriptCue]) {
    self.cues = cues
    currentTrack = nil
    updatePlayback()
  }

  override func onAppear() {
    isCollapsed = false
    resumeFollowing()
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
    if isFollowing {
      isFollowing = false
    }

    if isCollapsed == up {
      isCollapsed = !up
    }
  }

  override func onFollowTapped() {
    isCollapsed = false
    resumeFollowing()
  }

  private func resumeFollowing() {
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
      RunLoop.main.perform(inModes: [.common]) {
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
    guard UIApplication.shared.applicationState != .background else { return }

    let time = mediaProgress.currentTime
    updateAvailability(at: time + Self.seekTolerance)

    guard isShown else { return }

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

  private func updateAvailability(at time: TimeInterval) {
    guard currentTrack?.contains(time) != true else { return }

    let offsets = trackOffsets()
    guard let start = offsets.filter({ $0 <= time }).max() else { return }

    let track = start..<(offsets.filter { $0 > time }.min() ?? .infinity)
    currentTrack = track
    isAvailable = cues.contains { track.contains($0.start) }
  }
}
