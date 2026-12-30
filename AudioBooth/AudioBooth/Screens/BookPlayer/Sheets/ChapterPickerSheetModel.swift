import Models
import SwiftUI

final class ChapterPickerSheetViewModel: ChapterPickerSheet.Model {
  let player: AudioPlayer

  private var itemID: String
  private let podcastID: String?

  private let mediaProgress: MediaProgress
  private let playerManager = PlayerManager.shared

  init(
    itemID: String,
    podcastID: String?,
    chapters: [Models.Chapter],
    mediaProgress: MediaProgress,
    player: AudioPlayer
  ) {
    self.itemID = itemID
    self.podcastID = podcastID
    self.mediaProgress = mediaProgress
    self.player = player

    let convertedChapters = chapters.map { chapterInfo in
      ChapterPickerSheet.Model.Chapter(
        id: chapterInfo.id,
        title: chapterInfo.title,
        start: chapterInfo.start,
        end: chapterInfo.end
      )
    }

    let currentIndex = convertedChapters.index(for: mediaProgress.currentTime)

    super.init(
      chapters: convertedChapters,
      currentIndex: currentIndex
    )

    updateNavigation()
    observeMediaProgress()
  }

  private func observeMediaProgress() {
    withObservationTracking {
      _ = mediaProgress.currentTime
    } onChange: { [weak self] in
      guard let self else { return }
      RunLoop.main.perform {
        let time = self.mediaProgress.currentTime
        let newIndex =
          self.isShuffled
          ? self.chapters.unsortedIndex(for: time)
          : self.chapters.index(for: time)

        if self.repeatMode == .one,
          newIndex != self.currentIndex,
          self.currentIndex < self.chapters.count
        {
          let seekTime = self.chapters[self.currentIndex].start + 0.1
          self.player.seek(to: seekTime)
        } else {
          self.currentIndex = newIndex
        }

        self.updateNavigation()
        self.observeMediaProgress()
      }
    }
  }

  private func updateNavigation() {
    canGoPreviousChapter = currentIndex > 0
    let isLastChapter = currentIndex == chapters.count - 1
    let hasChapters = chapters.count > 1
    canGoNextChapter =
      !isLastChapter || !playerManager.queue.isEmpty
      || (hasChapters && SmartContinueResolver().isEnabled(currentPodcastID: podcastID))
  }

  override func onRepeatTapped() {
    switch repeatMode {
    case .off: repeatMode = .all
    case .all: repeatMode = .one
    case .one: repeatMode = .off
    }
  }

  override func onShuffleTapped() {
    isShuffled.toggle()
    if isShuffled {
      let current = chapters[currentIndex]
      var remaining = chapters
      remaining.remove(at: currentIndex)
      remaining.shuffle()
      chapters = [current] + remaining
      currentIndex = 0
    } else {
      let current = chapters[currentIndex]
      chapters.sort { $0.start < $1.start }
      currentIndex = chapters.firstIndex(of: current) ?? 0
    }
    updateNavigation()
  }

  override func onPreviousChapterTapped() {
    let currentChapter = chapters[currentIndex]
    let timeInCurrentChapter = mediaProgress.currentTime - currentChapter.start

    if timeInCurrentChapter < 2.0 && currentIndex > 0 {
      currentIndex -= 1
    }
    seek(to: chapters[currentIndex])
  }

  override func onNextChapterTapped() {
    guard currentIndex < chapters.count - 1 else {
      mediaProgress.currentTime = mediaProgress.duration
      player.pause()
      playerManager.playNext(isManual: true)
      return
    }
    currentIndex += 1
    seek(to: chapters[currentIndex])
  }

  override func onChapterTapped(at index: Int) {
    currentIndex = index
    seek(to: chapters[index])
  }

  private func seek(to chapter: Chapter) {
    let seekTime = chapter.start + 0.1
    PlaybackHistory.record(
      itemID: itemID,
      action: .chapter,
      title: chapter.title,
      position: seekTime,
      from: mediaProgress.currentTime
    )
    player.seek(to: seekTime)
    mediaProgress.lastPlayedAt = Date()
  }
}

extension Array where Element == ChapterPickerSheet.Model.Chapter {
  func index(for time: TimeInterval) -> Int {
    var end: TimeInterval = .infinity
    for (index, chapter) in enumerated().reversed() {
      if chapter.start..<end ~= time {
        return index
      }
      end = chapter.start
    }
    return 0
  }

  func unsortedIndex(for time: TimeInterval) -> Int {
    for (index, chapter) in enumerated() {
      if time >= chapter.start && time < chapter.end {
        return index
      }
    }
    return 0
  }
}
