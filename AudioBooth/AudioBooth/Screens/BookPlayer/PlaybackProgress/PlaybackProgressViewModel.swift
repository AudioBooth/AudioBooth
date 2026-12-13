import Combine
import Models
import SwiftUI

final class PlaybackProgressViewModel: PlaybackProgressView.Model {
  private var itemID: String
  private var player: AudioPlayer?
  private var chapters: ChapterPickerSheet.Model?
  private var speed: FloatPickerSheet.Model?
  private let preferences = UserPreferences.shared
  private var cancellables = Set<AnyCancellable>()
  private var lastBackgroundUpdate = Date.distantPast

  private let mediaProgress: MediaProgress

  init(itemID: String, mediaProgress: MediaProgress, title: String) {
    self.itemID = itemID
    self.mediaProgress = mediaProgress

    super.init(
      progress: 0,
      current: 0,
      remaining: 0,
      total: mediaProgress.duration,
      totalProgress: mediaProgress.progress,
      totalTimeRemaining: mediaProgress.remaining,
      title: title
    )

    observeMediaProgress()
    observePreferenceChanges()
    observeForeground()
  }

  private func observeMediaProgress() {
    withObservationTracking {
      _ = mediaProgress.currentTime
    } onChange: { [weak self] in
      guard let self else { return }
      RunLoop.main.perform {
        self.updateProgress()
        self.observeMediaProgress()
      }
    }
  }

  private func observeForeground() {
    NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
      .sink { [weak self] _ in
        self?.updateProgress()
      }
      .store(in: &cancellables)
  }

  func configure(
    player: AudioPlayer?,
    chapters: ChapterPickerSheet.Model?,
    speed: FloatPickerSheet.Model
  ) {
    self.player = player
    self.chapters = chapters
    self.speed = speed
    updateProgress()
  }

  func updateProgress() {
    guard !isDragging else { return }

    if UIApplication.shared.applicationState == .background {
      guard Date().timeIntervalSince(lastBackgroundUpdate) >= 10 else { return }
      lastBackgroundUpdate = Date()
    }

    total = mediaProgress.duration

    if preferences.showFullBookDuration {
      updateBookProgress()
    } else {
      updateChapterProgress()
    }

    updateChapterSupplement()
  }

  private func updateChapterSupplement() {
    guard let chapters, let currentChapter = chapters.current else {
      chapter = nil
      return
    }

    let time = clock(
      start: currentChapter.start,
      end: currentChapter.end,
      adjustsWithSpeed: preferences.chapterProgressionAdjustsWithSpeed
    )

    chapter = PlaybackProgressView.Model.Chapter(
      progress: chapters.currentProgress(currentTime: mediaProgress.currentTime),
      elapsed: time.elapsed,
      remaining: time.remaining
    )
  }

  private func updateBookProgress() {
    let overallProgress = total > 0 ? mediaProgress.currentTime / total : 0
    let book = clock(start: 0, end: total, adjustsWithSpeed: preferences.timeRemainingAdjustsWithSpeed)

    progress = overallProgress
    current = book.elapsed
    remaining = book.remaining
    totalProgress = overallProgress
    totalTimeElapsed = book.elapsed
    totalTimeRemaining = book.remaining
  }

  private func updateChapterProgress() {
    let currentTime = mediaProgress.currentTime
    let overallProgress = total > 0 ? currentTime / total : 0
    let book = clock(start: 0, end: total, adjustsWithSpeed: preferences.timeRemainingAdjustsWithSpeed)
    let adjustsWithSpeed = preferences.chapterProgressionAdjustsWithSpeed

    if let chapters, let currentChapter = chapters.current {
      let time = clock(start: currentChapter.start, end: currentChapter.end, adjustsWithSpeed: adjustsWithSpeed)
      progress = chapters.currentProgress(currentTime: currentTime)
      current = time.elapsed
      remaining = time.remaining
    } else {
      let time = clock(start: 0, end: total, adjustsWithSpeed: adjustsWithSpeed)
      progress = overallProgress
      current = time.elapsed
      remaining = time.remaining
    }

    totalProgress = overallProgress
    totalTimeElapsed = book.elapsed
    totalTimeRemaining = book.remaining
  }

  private func clock(
    start: TimeInterval,
    end: TimeInterval,
    adjustsWithSpeed: Bool
  ) -> (elapsed: TimeInterval, remaining: TimeInterval) {
    let rate = adjustsWithSpeed ? speed?.value ?? 1 : 1
    let now = (mediaProgress.currentTime / rate).rounded(.down)
    let elapsed = max(0, now - (start / rate).rounded(.down))
    let remaining = max(0, (end / rate).rounded(.down) - now)
    return (elapsed, remaining)
  }

  override func onProgressChanged(_ progress: Double) {
    guard let player else { return }

    let currentTime: TimeInterval
    if !preferences.showFullBookDuration, let chapter = chapters?.current {
      let duration = chapter.end - chapter.start
      currentTime = min(max(chapter.start + (duration * progress), chapter.start + 0.1), chapter.end - 0.1)
    } else {
      currentTime = total * progress
    }

    mediaProgress.currentTime = currentTime
    mediaProgress.lastPlayedAt = Date()
    mediaProgress.lastUpdate = Date()
    if mediaProgress.duration > 0, mediaProgress.duration.isFinite {
      mediaProgress.progress = currentTime / mediaProgress.duration
    }
    try? mediaProgress.save()

    player.seek(to: currentTime)
    PlaybackHistory.record(itemID: itemID, action: .seek, position: currentTime)
    updateProgress()
  }

  private func observePreferenceChanges() {
    preferences.objectWillChange
      .debounce(for: .milliseconds(100), scheduler: RunLoop.main)
      .sink { [weak self] _ in
        self?.updateProgress()
      }
      .store(in: &cancellables)
  }
}
