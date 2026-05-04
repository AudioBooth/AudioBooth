import API
import Combine
import Foundation
import Logging
import Models
import Nuke
import SwiftUI

final class TVPlayerViewModel: TVPlayerView.Model {
  private let audiobookshelf = Audiobookshelf.shared
  private let sessionManager = TVSessionManager.shared

  private var audioPlayer: TVAudioPlayer?
  private var nowPlaying: TVNowPlayingManager?
  private var cancellables = Set<AnyCancellable>()
  private var mediaProgress: MediaProgress
  private var item: (any PlayableItem)?

  private var chapters: [API.Book.Media.Chapter] = []
  private var currentChapterIndex: Int = 0

  private let skipForwardInterval: TimeInterval = 30
  private let skipBackwardInterval: TimeInterval = 15

  private static let speedKey = "playbackSpeed"
  private static let presetsKey = "speedPresets"
  private static let defaultPresets: [Float] = [0.7, 1.0, 1.2, 1.5, 1.7, 2.0]
  private static let minSpeed: Float = 0.5
  private static let maxSpeed: Float = 3.5
  private static let speedStep: Float = 0.05
  private let sharedDefaults = UserDefaults(suiteName: "group.me.jgrenier.audioBS")

  init(book: Book, startTime: TimeInterval? = nil) {
    do {
      self.mediaProgress = try MediaProgress.getOrCreate(for: book.id, duration: book.duration)
    } catch {
      fatalError("Failed to create MediaProgress for book \(book.id): \(error)")
    }

    if let startTime {
      self.mediaProgress.currentTime = startTime
    }

    self.chapters = book.chapters ?? []

    let savedSpeed: Float
    if let bookSpeed = mediaProgress.playbackSpeed, bookSpeed > 0 {
      savedSpeed = Float(bookSpeed)
    } else {
      let fallback =
        UserDefaults(suiteName: "group.me.jgrenier.audioBS")?.double(forKey: Self.speedKey)
        ?? UserDefaults.standard.double(forKey: Self.speedKey)
      savedSpeed = fallback > 0 ? Float(fallback) : 1.0
    }

    super.init(
      id: book.id,
      title: book.title,
      author: book.authorName,
      narrator: book.media.metadata.narratorName,
      coverURL: book.coverURL(raw: true),
      duration: book.duration,
      playbackSpeed: savedSpeed,
      speedPresets: Self.loadPresets(),
      chapterItems: (book.chapters ?? []).map {
        TVPlayerView.ChapterItem(id: $0.id, title: $0.title, start: $0.start, end: $0.end)
      }
    )

    updateChapterInfo()
    loadBackgroundColor()
  }

  override func onAppear() {
    guard audioPlayer == nil else { return }
    Task {
      await setupSession()
    }
  }

  override func onDisappear() {}

  override func onStop() {
    audioPlayer?.stop()
    nowPlaying?.clear()
    Task {
      await sessionManager.closeSession()
    }
  }

  override func onPlayPauseTapped() {
    guard let audioPlayer else { return }
    if audioPlayer.isPlaying {
      audioPlayer.pause()
    } else {
      audioPlayer.resume()
    }
  }

  override func onSkipForward() {
    guard let audioPlayer else { return }
    let newTime = min(audioPlayer.time + skipForwardInterval, duration)
    audioPlayer.seek(to: newTime)
  }

  override func onSkipBackward() {
    guard let audioPlayer else { return }
    let newTime = max(audioPlayer.time - skipBackwardInterval, 0)
    audioPlayer.seek(to: newTime)
  }

  override func onPreviousChapter() {
    guard currentChapterIndex > 0 else { return }
    let chapter = chapters[currentChapterIndex - 1]
    audioPlayer?.seek(to: chapter.start)
  }

  override func onNextChapter() {
    guard currentChapterIndex < chapters.count - 1 else { return }
    let chapter = chapters[currentChapterIndex + 1]
    audioPlayer?.seek(to: chapter.start)
  }

  override func onSpeedIncrease() {
    setSpeed(min(playbackSpeed + Self.speedStep, Self.maxSpeed))
  }

  override func onSpeedDecrease() {
    setSpeed(max(playbackSpeed - Self.speedStep, Self.minSpeed))
  }

  override func onSpeedPresetSelected(_ speed: Float) {
    setSpeed(speed)
  }

  private static func loadPresets() -> [Float] {
    if let saved = UserDefaults.standard.array(forKey: presetsKey) as? [Double], !saved.isEmpty {
      return saved.map { Float($0) }
    }
    return defaultPresets
  }

  private func setSpeed(_ rawSpeed: Float) {
    let rounded = (rawSpeed / Self.speedStep).rounded() * Self.speedStep
    let clamped = min(max(rounded, Self.minSpeed), Self.maxSpeed)
    playbackSpeed = clamped
    mediaProgress.playbackSpeed = Double(clamped)
    sharedDefaults?.set(clamped, forKey: Self.speedKey)
    UserDefaults.standard.set(clamped, forKey: Self.speedKey)
    audioPlayer?.rate = clamped
  }

  override func onChapterSelected(_ chapter: TVPlayerView.ChapterItem) {
    audioPlayer?.seek(to: chapter.start)
  }

  private func setupSession() async {
    isLoading = true

    do {
      let playableItem = try await sessionManager.ensureSession(
        itemID: id,
        mediaProgress: mediaProgress
      )
      self.item = playableItem

      let player = TVAudioPlayer(mediaProgress: mediaProgress)
      self.audioPlayer = player
      player.rate = playbackSpeed

      let session = sessionManager.current
      player.prepare(
        tracks: playableItem.orderedTracks,
        urlResolver: { track in
          session?.url(for: track) ?? track.localPath
        }
      )

      guard player.hasContent else {
        isLoading = false
        return
      }

      setupPlayerCallbacks(player)

      nowPlaying = TVNowPlayingManager(
        title: title,
        author: author,
        coverURL: coverURL,
        currentTime: mediaProgress.currentTime,
        duration: duration
      )

      nowPlaying?.configure(
        player: player,
        onPlay: { [weak self] in self?.audioPlayer?.resume() },
        onPause: { [weak self] in self?.audioPlayer?.pause() },
        onSkipForward: { [weak self] in self?.onSkipForward() },
        onSkipBackward: { [weak self] in self?.onSkipBackward() },
        onSeek: { [weak self] time in self?.audioPlayer?.seek(to: time) }
      )

      currentTime = mediaProgress.currentTime
      progress = duration > 0 ? currentTime / duration : 0
      updateChapterInfo()

      isLoading = false
    } catch {
      AppLogger.player.error("Failed to setup session: \(error)")
      isLoading = false
    }
  }

  private func setupPlayerCallbacks(_ player: TVAudioPlayer) {
    player.events
      .sink { [weak self] event in
        guard let self else { return }
        switch event {
        case .timeUpdate(let time):
          self.currentTime = time
          self.progress = self.duration > 0 ? time / self.duration : 0
          self.mediaProgress.currentTime = time
          if let session = self.sessionManager.current {
            session.pendingListeningTime += 0.5
          }
          self.updateChapterInfo()
          self.syncProgressIfNeeded()

        case .stateChanged(let state):
          self.isPlaying = state == .playing
          self.nowPlaying?.update()
          if state == .playing {
            self.sessionManager.notifyPlaybackStarted()
          } else {
            self.sessionManager.notifyPlaybackStopped()
          }

        case .finished:
          self.isPlaying = false
          self.mediaProgress.isFinished = true
          Task {
            await self.sessionManager.closeSession()
          }

        case .seek(let time):
          self.currentTime = time
          self.progress = self.duration > 0 ? time / self.duration : 0
          self.mediaProgress.currentTime = time
          self.updateChapterInfo()

        case .stalled:
          break

        case .rateChanged(let rate):
          self.playbackSpeed = rate

        case .error:
          self.isPlaying = false
        }
      }
      .store(in: &cancellables)
  }

  private func syncProgressIfNeeded() {
    Task {
      await sessionManager.syncProgress(currentTime: currentTime)
    }
  }

  private func updateChapterInfo() {
    guard !chapters.isEmpty else {
      hasPreviousChapter = false
      hasNextChapter = false
      chapterProgress = progress
      chapterCurrentTime = currentTime
      chapterDuration = duration
      return
    }

    let time = currentTime
    for (index, chapter) in chapters.enumerated() {
      if time >= chapter.start && time < chapter.end {
        currentChapterIndex = index
        currentChapterTitle = chapter.title
        hasPreviousChapter = index > 0
        hasNextChapter = index < chapters.count - 1
        let chapterLen = chapter.end - chapter.start
        chapterCurrentTime = time - chapter.start
        chapterDuration = chapterLen
        chapterProgress = chapterLen > 0 ? chapterCurrentTime / chapterLen : 0
        return
      }
    }

    if let last = chapters.last, time >= last.end {
      currentChapterIndex = chapters.count - 1
      currentChapterTitle = last.title
      hasPreviousChapter = chapters.count > 1
      hasNextChapter = false
      let chapterLen = last.end - last.start
      chapterCurrentTime = chapterLen
      chapterDuration = chapterLen
      chapterProgress = 1
    }
  }

  private func loadBackgroundColor() {
    guard let coverURL else { return }
    Task {
      let request = ImageRequest(url: coverURL)
      guard let image = try? await ImagePipeline.shared.image(for: request),
        let uiColor = image.averageColor
      else { return }
      withAnimation(.easeIn(duration: 0.5)) {
        self.backgroundColor = Color(uiColor)
      }
    }
  }
}
