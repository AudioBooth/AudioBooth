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
  private var currentChapterIndex = 0
  private var lastSyncedTime: TimeInterval = 0
  private var lastPlaybackAt: Date?
  private var hasExplicitStartTime = false
  private var isRecreatingSession = false

  private static let skipForwardInterval: TimeInterval = 30
  private static let skipBackwardInterval: TimeInterval = 15
  private static let speedKey = "playbackSpeed"
  private static let presetsKey = "speedPresets"
  private static let defaultPresets: [Float] = [0.7, 1.0, 1.2, 1.5, 1.7, 2.0]
  private static let minSpeed: Float = 0.5
  private static let maxSpeed: Float = 3.5
  private static let speedStep: Float = 0.05
  private static let sharedDefaults = UserDefaults.appGroup

  init(book: Book, startTime: TimeInterval? = nil) {
    mediaProgress =
      (try? MediaProgress.getOrCreate(for: book.id, duration: book.duration))
      ?? MediaProgress(bookID: book.id, duration: book.duration)

    if let startTime {
      mediaProgress.currentTime = startTime
      hasExplicitStartTime = true
    }

    chapters = book.chapters ?? []

    super.init()

    id = book.id
    title = book.title
    author = book.authorName
    narrator = book.media.metadata.narratorName
    coverURL = book.coverURL(raw: true)
    duration = book.duration
    playbackSpeed = Self.savedSpeed(from: mediaProgress)
    speedPresets = Self.loadPresets()
    chapterItems = chapters.map {
      TVPlayerView.ChapterItem(id: $0.id, title: $0.title, start: $0.start, end: $0.end)
    }

    updateChapterInfo()
    loadBackgroundColor()
  }

  override func onAppear() {
    guard audioPlayer == nil else { return }
    Task {
      await setupSession()
    }
  }

  override func onStop() {
    persistProgress()
    audioPlayer?.stop()
    nowPlaying?.clear()
    Task {
      await sessionManager.closeSession()
    }
  }

  override func onPlayPauseTapped() {
    guard let audioPlayer else { return }
    audioPlayer.isPlaying ? audioPlayer.pause() : resume()
  }

  private func resume() {
    if sessionManager.current == nil {
      recreateSession(reloadingPlayer: true)
    } else {
      audioPlayer?.resume()
    }
  }

  override func onSkipForward() {
    guard let audioPlayer else { return }
    audioPlayer.seek(to: min(audioPlayer.time + Self.skipForwardInterval, duration))
  }

  override func onSkipBackward() {
    guard let audioPlayer else { return }
    audioPlayer.seek(to: max(audioPlayer.time - Self.skipBackwardInterval, 0))
  }

  override func onPreviousChapter() {
    seekToChapter(at: currentChapterIndex - 1)
  }

  override func onNextChapter() {
    seekToChapter(at: currentChapterIndex + 1)
  }

  private func seekToChapter(at index: Int) {
    guard chapters.indices.contains(index) else { return }
    audioPlayer?.seek(to: chapters[index].start)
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
    guard let saved = UserDefaults.standard.array(forKey: presetsKey) as? [Double], !saved.isEmpty
    else { return defaultPresets }
    return saved.map { Float($0) }
  }

  private static func savedSpeed(from mediaProgress: MediaProgress) -> Float {
    if let bookSpeed = mediaProgress.playbackSpeed, bookSpeed > 0 {
      return Float(bookSpeed)
    }
    let fallback = sharedDefaults.double(forKey: speedKey)
    return fallback > 0 ? Float(fallback) : 1.0
  }

  private func setSpeed(_ rawSpeed: Float) {
    let rounded = (rawSpeed / Self.speedStep).rounded() * Self.speedStep
    let clamped = min(max(rounded, Self.minSpeed), Self.maxSpeed)
    playbackSpeed = clamped
    mediaProgress.playbackSpeed = Double(clamped)
    Self.sharedDefaults.set(clamped, forKey: Self.speedKey)
    UserDefaults.standard.set(clamped, forKey: Self.speedKey)
    audioPlayer?.rate = clamped
  }

  override func onChapterSelected(_ chapter: TVPlayerView.ChapterItem) {
    audioPlayer?.seek(to: chapter.start)
  }

  private func setupSession() async {
    isLoading = true
    defer { isLoading = false }

    guard
      let playableItem = try? await sessionManager.ensureSession(
        itemID: id,
        mediaProgress: mediaProgress,
        preferServerTime: !hasExplicitStartTime
      )
    else {
      AppLogger.player.error("Failed to setup session")
      return
    }
    item = playableItem

    let player = TVAudioPlayer(
      mediaProgress: mediaProgress,
      headers: audiobookshelf.authentication.server?.customHeaders
    )
    audioPlayer = player
    player.rate = playbackSpeed

    player.prepare(tracks: playableItem.orderedTracks) { [sessionManager] in
      sessionManager.current?.url(for: $0) ?? $0.localPath
    }

    guard player.hasContent else { return }

    player.events
      .sink { [weak self] in self?.handle($0) }
      .store(in: &cancellables)
    setupNowPlaying(for: player)

    currentTime = mediaProgress.currentTime
    progress = duration > 0 ? currentTime / duration : 0
    updateChapterInfo()
  }

  private func setupNowPlaying(for player: TVAudioPlayer) {
    let manager = TVNowPlayingManager(
      id: id,
      title: title,
      author: author,
      coverURL: coverURL,
      currentTime: mediaProgress.currentTime,
      duration: duration
    )
    manager.configure(
      player: player,
      onPlay: { [weak self] in self?.resume() },
      onPause: { [weak self] in self?.audioPlayer?.pause() },
      onSkipForward: { [weak self] in self?.onSkipForward() },
      onSkipBackward: { [weak self] in self?.onSkipBackward() }
    )
    nowPlaying = manager
  }

  private func handle(_ event: TVAudioPlayer.Event) {
    switch event {
    case .timeUpdate(let time):
      updateTime(time)
      if abs(time - lastSyncedTime) >= 10 {
        lastSyncedTime = time
        updateMediaProgress()
      }

    case .seek(let time):
      updateTime(time)

    case .stateChanged(let state):
      let playing = state == .playing
      if playing != isPlaying { persistProgress() }
      isPlaying = playing
      if playing {
        lastPlaybackAt = Date()
        Task { await TVTopShelfManager.shared.moveToFront(id: id, title: title, coverURL: coverURL) }
      } else {
        accrueListeningTime()
        lastPlaybackAt = nil
        Task { await sessionManager.syncProgress(currentTime: currentTime) }
      }
      playing ? sessionManager.notifyPlaybackStarted() : sessionManager.notifyPlaybackStopped()

    case .finished:
      isPlaying = false
      try? MediaProgress.markAsFinished(for: id)
      Task { await sessionManager.closeSession() }

    case .rateChanged(let rate):
      playbackSpeed = rate

    case .error:
      isPlaying = false
      if sessionManager.current == nil {
        recreateSession()
      }

    case .stalled:
      break
    }
  }

  private func updateMediaProgress() {
    if isPlaying, sessionManager.current == nil {
      recreateSession()
      return
    }

    accrueListeningTime()
    persistProgress()
    Task { await sessionManager.syncProgress(currentTime: currentTime) }
  }

  private func accrueListeningTime() {
    guard let lastPlaybackAt else { return }
    let now = Date()
    let elapsed = now.timeIntervalSince(lastPlaybackAt)
    if elapsed > 0 {
      sessionManager.current?.pendingListeningTime += elapsed
    }
    self.lastPlaybackAt = now
  }

  private func recreateSession(reloadingPlayer: Bool = false) {
    guard !isRecreatingSession else { return }
    isRecreatingSession = true
    AppLogger.player.warning("Playback active with no session - recreating session")
    Task {
      defer { isRecreatingSession = false }
      _ = try? await sessionManager.ensureSession(
        itemID: id,
        mediaProgress: mediaProgress,
        preferServerTime: false
      )
      if reloadingPlayer {
        audioPlayer?.reload()
      }
    }
  }

  private func updateTime(_ time: TimeInterval) {
    currentTime = time
    progress = duration > 0 ? time / duration : 0
    mediaProgress.currentTime = time
    updateChapterInfo()
  }

  private func persistProgress() {
    try? MediaProgress.updateProgress(
      for: id,
      currentTime: currentTime,
      duration: duration,
      progress: progress
    )
  }

  private func updateChapterInfo() {
    guard !chapters.isEmpty else {
      hasPreviousChapter = false
      hasNextChapter = false
      currentChapterID = nil
      chapterCurrentTime = currentTime
      chapterDuration = duration
      chapterProgress = progress
      return
    }

    let time = currentTime
    let index = chapters.firstIndex { time >= $0.start && time < $0.end } ?? chapters.count - 1
    let chapter = chapters[index]
    let chapterLen = chapter.end - chapter.start
    let elapsed = min(max(time - chapter.start, 0), chapterLen)

    currentChapterIndex = index
    currentChapterTitle = chapter.title
    currentChapterID = chapter.id
    hasPreviousChapter = index > 0
    hasNextChapter = index < chapters.count - 1
    chapterCurrentTime = elapsed
    chapterDuration = chapterLen
    chapterProgress = chapterLen > 0 ? elapsed / chapterLen : 0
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
