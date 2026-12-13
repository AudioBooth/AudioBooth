import API
import AVFoundation
import Combine
import Logging
import MediaPlayer
import Models
import Nuke
import SwiftData
import SwiftUI

final class BookPlayerModel: BookPlayer.Model {
  private let audiobookshelf = Audiobookshelf.shared
  private let playerManager = PlayerManager.shared
  private let sessionManager = SessionManager.shared
  private let userPreferences = UserPreferences.shared

  private let audioSession = AVAudioSession.sharedInstance()
  private var player: AudioPlayer?

  private var cancellables = Set<AnyCancellable>()
  private var item: (any PlayableItem)? {
    didSet { updateHasEbook() }
  }
  private var itemObservation: Task<Void, Never>?
  private var hasServerEbook = false {
    didSet { updateHasEbook() }
  }
  private var mediaProgress: MediaProgress
  private var episodeID: String?
  private var lastSyncedTime: Double = 0
  private var pendingPlay: Bool = false
  private var pendingSeekTime: TimeInterval?

  private var lastPlaybackAt: Date?

  private let downloadManager = DownloadManager.shared

  private var nowPlaying: NowPlayingManager
  private var widgetManager: WidgetManager

  private var recoveryAttempts = 0
  private var maxRecoveryAttempts = 3
  private var isRecovering = false
  private var recoveredPosition: TimeInterval = 0
  private var interruption: (beganAt: Date, wasRouteDisconnect: Bool)?
  private var positionedAt: Date?
  private var positionSyncCheck: Task<Void, Never>?
  private var positionSyncShownAt: TimeInterval?

  private static let secondsOfListeningBeforeDismissing: TimeInterval = 30
  private var volumeObservation: NSKeyValueObservation?
  private var hasPlayedThisSession = false
  private var hasRecordedCompletion = false
  private var narrationProgressSync: NarrationProgressSync?
  private var hasLoadedTranscript = false

  convenience init(_ book: Book) {
    self.init(
      id: book.id,
      item: nil,
      title: book.title,
      author: book.authorName,
      coverURL: book.coverURL(raw: true),
      nowPlayingCoverURL: book.coverURL(raw: true),
      widgetCoverURL: book.coverURL(raw: false),
      duration: book.duration > 0 ? book.duration : (try? LocalBook.fetch(bookID: book.id))?.duration ?? 0
    )
    hasServerEbook = book.mediaType.contains(.ebook)
  }

  convenience init(_ item: LocalBook) {
    self.init(
      id: item.bookID,
      item: item,
      title: item.title,
      author: item.authorNames,
      coverURL: item.coverURL(raw: true),
      nowPlayingCoverURL: item.coverURL(raw: true),
      widgetCoverURL: item.coverURL(raw: false),
      duration: item.duration
    )
    if item.ebookFile == nil {
      loadServerEbook()
    }
  }

  convenience init(_ episode: LocalEpisode) {
    self.init(
      id: episode.episodeID,
      podcastID: episode.podcast?.podcastID,
      episodeID: episode.episodeID,
      item: episode,
      title: episode.title,
      author: episode.podcast?.author,
      podcastTitle: episode.podcast?.title,
      coverURL: episode.coverURL,
      nowPlayingCoverURL: episode.coverURL(raw: true),
      widgetCoverURL: episode.coverURL(),
      duration: episode.duration
    )
  }

  convenience init(
    _ episode: PodcastEpisode,
    podcastID: String,
    podcastTitle: String,
    podcastAuthor: String?,
    coverURL: URL?
  ) {
    self.init(
      id: episode.id,
      podcastID: podcastID,
      episodeID: episode.id,
      item: nil,
      title: episode.title,
      author: podcastAuthor,
      podcastTitle: podcastTitle,
      coverURL: coverURL,
      nowPlayingCoverURL: coverURL,
      widgetCoverURL: coverURL,
      duration: episode.duration ?? 0
    )
  }

  private init(
    id: String,
    podcastID: String? = nil,
    episodeID: String? = nil,
    item: (any PlayableItem)?,
    title: String,
    author: String?,
    podcastTitle: String? = nil,
    coverURL: URL?,
    nowPlayingCoverURL: URL?,
    widgetCoverURL: URL?,
    duration: TimeInterval
  ) {
    self.item = item
    self.episodeID = episodeID

    do {
      self.mediaProgress = try MediaProgress.getOrCreate(for: id, duration: duration)
    } catch {
      fatalError("Failed to create MediaProgress for \(id): \(error)")
    }

    nowPlaying = NowPlayingManager(
      id: id,
      title: title,
      author: author,
      podcastTitle: podcastTitle,
      coverURL: nowPlayingCoverURL,
      current: mediaProgress.currentTime,
      duration: mediaProgress.duration
    )

    widgetManager = WidgetManager(
      id: id,
      title: title,
      author: author,
      coverURL: widgetCoverURL
    )

    let isBook = episodeID == nil

    super.init(
      id: id,
      podcastID: podcastID,
      title: title,
      author: author,
      coverURL: coverURL,
      speed: FloatPickerSheet.Model(),
      timer: TimerPickerSheet.Model(),
      bookmarks: isBook ? BookmarkViewerSheet.Model() : nil,
      history: PlaybackHistorySheet.Model(),
      playbackProgress: PlaybackProgressViewModel(itemID: id, mediaProgress: mediaProgress, title: title)
    )

    updateHasEbook()
    setupDownloadStateBinding()
    if isBook {
      setupPageMatch()
      refreshPositionSyncOffer()
    }
    setupHistory()

    onLoad()
  }

  isolated deinit {
    itemObservation?.cancel()
    positionSyncCheck?.cancel()
  }

  override var secondsFromStartOfBook: TimeInterval {
    player?.time ?? mediaProgress.currentTime
  }

  override func onTogglePlaybackTapped() {
    if isPlaying {
      onPauseTapped()
    } else {
      onPlayTapped()
    }
  }

  override func onPauseTapped() {
    pendingPlay = false
    interruption = nil
    player?.pause()
  }

  override func onPlayTapped() {
    if timer.extendIfNeeded() { return }

    guard player != nil, !isLoading else {
      pendingPlay = true
      return
    }

    var restartedFromEnd = false
    var pendingResumeSeek: TimeInterval?
    if mediaProgress.duration > 0, mediaProgress.duration.isFinite, mediaProgress.remaining <= 1 {
      restartedFromEnd = true
      pendingResumeSeek = 0
      mediaProgress.restart()
      hasRecordedCompletion = false
      positionedAt = Date()
      if let chapters {
        chapters.currentIndex = chapters.isShuffled ? chapters.chapters.unsortedIndex(for: 0) : 0
      }
      if let session = sessionManager.current,
        session.libraryItemID == (podcastID ?? id),
        session.episodeID == episodeID
      {
        session.currentTime = 0
        try? session.save()
      }
      if sessionManager.current != nil {
        player?.seek(to: 0)
      }
      syncUnfinishedProgress(currentTime: 0)
    } else if mediaProgress.isFinished {
      mediaProgress.clearFinished()
      if mediaProgress.duration > 0, mediaProgress.duration.isFinite {
        mediaProgress.progress = mediaProgress.currentTime / mediaProgress.duration
      } else if mediaProgress.currentTime == 0 {
        mediaProgress.progress = 0
      }
      hasRecordedCompletion = false
      try? mediaProgress.save()
      pendingResumeSeek = mediaProgress.currentTime
      syncUnfinishedProgress(currentTime: mediaProgress.currentTime)
    }

    isLoading = true

    if sessionManager.current == nil {
      AppLogger.player.warning("Session was closed, recreating and reloading player")

      pendingPlay = true
      if let pendingResumeSeek {
        pendingSeekTime = pendingResumeSeek
      }
      Task {
        do {
          try await setupSession(forceTranscode: false)
          AppLogger.player.info("Session recreated successfully")

          guard playerManager.current === self else {
            isLoading = false
            pendingPlay = false
            return
          }

          let shouldResume = pendingPlay
          pendingPlay = false

          if isPlayerUsingRemoteURL() {
            AppLogger.player.info("Player using remote URLs, reloading with new session")
            reloadPlayer()
          } else if restartedFromEnd {
            player?.seek(to: 0)
          }
          isLoading = false
          if shouldResume {
            resumePlayback()
          }
        } catch {
          AppLogger.player.error("Failed to recreate session: \(error)")
          if pendingResumeSeek != nil {
            pendingSeekTime = nil
          }
          isLoading = false
          pendingPlay = false
          guard playerManager.current === self else { return }
          Toast(error: "Couldn't reconnect. Please try again.").show()
        }
      }
      return
    }

    resumePlayback()
  }

  private func resumePlayback() {
    guard let player else { return }

    if !hasPlayedThisSession, userPreferences.smartRewindOnSessionStart {
      applySmartRewind(reason: .sessionStart)
    } else {
      applySmartRewind(reason: .afterPause)
    }
    hasPlayedThisSession = true

    lastSyncedTime = mediaProgress.currentTime
    player.resume()

    if !isCasting, userPreferences.pauseAtZeroVolume, audioSession.outputVolume == 0 {
      raiseVolumeOrPause()
    }

    if let timerViewModel = timer as? TimerPickerSheetViewModel {
      timerViewModel.activateAutoTimerIfNeeded()
    }

    pendingPlay = false
  }

  private func raiseVolumeOrPause() {
    AppLogger.player.info("Playback started with volume at 0, raising system volume")
    MPVolumeView.setSystemVolume(0.3)

    Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(500))
      guard let self, self.audioSession.outputVolume == 0 else { return }
      AppLogger.player.info("Volume still at 0 after raising, pausing playback")
      self.onPauseTapped()
    }
  }

  override func onSkipForwardTapped(seconds: Double) {
    guard let player else { return }
    let currentTime = player.time
    let newTime = currentTime + seconds
    seekToTime(newTime)
  }

  override func onSkipBackwardTapped(seconds: Double) {
    guard let player else { return }
    let currentTime = player.time
    let newTime = max(0, currentTime - seconds)
    seekToTime(newTime)
  }

  override func onBookmarksTapped() {
    if let player {
      bookmarks?.currentTime = Int(ceil(player.time))
    }
    bookmarks?.isPresented = true
  }

  override func onLockTapped() {
    super.onLockTapped()
    transcript?.onFollowTapped()
  }

  func getCurrentTime() -> Int? {
    guard let player else { return nil }
    return Int(ceil(player.time))
  }

  override func onPageMatchTapped() {
    guard let localBook = try? LocalBook.fetch(bookID: id) else {
      Toast(error: String(localized: "This audiobook isn't available on this device yet.")).show()
      return
    }

    let model = PageMatchViewModel(context: BookSyncContext(localBook: localBook))
    model.onFinished = { [weak self] in
      self?.pageMatch = nil
    }
    pageMatch = model
  }

  private func updateHasEbook() {
    let value = hasServerEbook || (item as? LocalBook)?.ebookFile != nil
    if hasEbook != value {
      hasEbook = value
    }
  }

  private func loadServerEbook() {
    Task {
      guard let book = try? await Audiobookshelf.shared.books.fetch(id: id) else { return }
      hasServerEbook = book.mediaType.contains(.ebook)
    }
  }

  override func onReadTapped() {
    if let localBook = item as? LocalBook, localBook.ebookLocalPath != nil {
      playerManager.openLocalBookAsEbook(localBook)
      return
    }

    Task {
      do {
        let book = try await Audiobookshelf.shared.books.fetch(id: id)
        playerManager.openRemoteBookAsEbook(book)
      } catch {
        Toast(error: String(localized: "Ebook not available")).show()
      }
    }
  }

  private func setupPageMatch() {
    guard #available(iOS 26.0, *), PageScannerView.isSupported else { return }
    supportsPageMatch = true
  }

  override func onPositionSyncOfferAccepted() {
    onPositionSyncTapped()
  }

  override func onPositionSyncTapped() {
    positionSyncMessage = nil
    positionSyncShownAt = nil

    guard let localBook = try? LocalBook.fetch(bookID: id) else {
      Toast(error: String(localized: "This audiobook isn't available on this device yet.")).show()
      return
    }

    let model = PositionSyncViewModel(context: BookSyncContext(localBook: localBook))
    model.onFinished = { [weak self] in
      self?.positionSync = nil
    }
    positionSync = model
  }

  override func onPositionSyncDismissed(_ scope: PositionSyncOffer.Dismissal) {
    positionSyncMessage = nil
    positionSyncShownAt = nil
    positionSyncCheck?.cancel()

    guard let ebookProgress = mediaProgress.ebookProgress else { return }
    PositionSyncOffer.dismiss(.toAudiobook, bookID: id, at: ebookProgress, scope: scope)
  }

  override func onAppear() {
    refreshPositionSyncOffer()
    loadTranscript()
  }

  private func loadTranscript() {
    guard !hasLoadedTranscript, episodeID == nil || podcastID != nil else { return }
    hasLoadedTranscript = true

    let itemID = podcastID ?? id
    let episodeID = episodeID

    Task { [weak self] in
      if let cached = await TranscriptLoader.cached(itemID: itemID, episodeID: episodeID) {
        self?.showTranscript(cached)
      }

      if let cues = await TranscriptLoader.load(itemID: itemID, episodeID: episodeID) {
        self?.showTranscript(cues)
      } else {
        self?.hasLoadedTranscript = false
      }
    }
  }

  private func showTranscript(_ cues: [TranscriptCue]) {
    guard !cues.isEmpty else {
      transcript = nil
      return
    }

    if let transcript = transcript as? TranscriptViewModel {
      guard transcript.cues != cues else { return }
      transcript.update(cues: cues)
    } else {
      transcript = TranscriptViewModel(
        cues: cues,
        mediaProgress: mediaProgress,
        playbackRate: { [weak self] in
          guard let self, self.isPlaying, !self.isLoading else { return 0 }
          return self.speed.value
        },
        onSeek: { [weak self] time in
          self?.seekToTime(time)
        }
      )
    }
  }

  private func refreshPositionSyncOffer() {
    guard #available(iOS 26.0, *) else { return }

    guard positionSyncMessage == nil, positionSyncCheck == nil,
      UIApplication.shared.applicationState == .active
    else {
      return
    }

    guard playerManager.reader?.readAlong?.status.isActive != true else {
      AppLogger.readAlong.info("Catch Up: Read Along is running, leaving the narration session alone")
      return
    }

    guard let context = pendingPositionSyncOffer() else { return }

    positionSyncCheck = Task { [weak self] in
      defer { self?.positionSyncCheck = nil }
      await self?.verifyPositionSyncOffer(context)
    }
  }

  private func dismissPositionSyncIfListeningOn(at time: TimeInterval) {
    guard positionSyncMessage != nil, let shown = positionSyncShownAt else { return }
    guard time - shown >= Self.secondsOfListeningBeforeDismissing else { return }

    positionSyncMessage = nil
    positionSyncShownAt = nil

    guard let ebookProgress = mediaProgress.ebookProgress else { return }
    PositionSyncOffer.dismiss(.toAudiobook, bookID: id, at: ebookProgress)
    AppLogger.readAlong.info("Catch Up: dismissed, you kept listening from here")
  }

  private func updateNarrationProgress() {
    if narrationProgressSync == nil, let localBook = item as? LocalBook {
      narrationProgressSync = NarrationProgressSync(book: localBook, mediaProgress: mediaProgress)
    }
    narrationProgressSync?.update()
  }

  private func pendingPositionSyncOffer() -> BookSyncContext? {
    guard UserPreferences.shared.positionSyncOffers,
      (try? LocalBook.fetch(bookID: id))?.hasImportedNarration != true
    else {
      return nil
    }

    guard let ebookProgress = mediaProgress.ebookProgress else {
      AppLogger.readAlong.info("Catch Up: no ebook progress recorded for \(self.id)")
      return nil
    }

    let ebook: String = String(format: "%.4f", ebookProgress)
    let audio: String = String(format: "%.4f", mediaProgress.progress)
    let written: String = "\(mediaProgress.lastUpdate)"
    AppLogger.readAlong.info(
      "Catch Up: ebook \(ebook), audio \(audio) at \(Int(self.mediaProgress.currentTime))s, written \(written)"
    )

    guard
      PositionSyncOffer.needsCheck(
        .toAudiobook,
        bookID: id,
        audioTime: mediaProgress.currentTime,
        ebookProgress: ebookProgress
      )
    else {
      AppLogger.readAlong.info("Catch Up: neither position has moved since the last check")
      return nil
    }

    if let dismissal = PositionSyncOffer.dismissal(
      .toAudiobook,
      bookID: id,
      at: ebookProgress,
      duration: mediaProgress.duration
    ) {
      AppLogger.readAlong.info(
        "Catch Up: suppressed, already synced or dismissed for scope '\(dismissal.rawValue)'"
      )
      return nil
    }

    guard let localBook = try? LocalBook.fetch(bookID: id) else { return nil }
    let context = BookSyncContext(localBook: localBook)

    guard context.hasEbook else {
      AppLogger.readAlong.info("Catch Up: the ebook is not downloaded")
      return nil
    }

    guard context.isDownloaded else {
      AppLogger.readAlong.info("Catch Up: the audiobook is not fully downloaded")
      return nil
    }

    return context
  }

  @available(iOS 26.0, *)
  private func verifyPositionSyncOffer(_ context: BookSyncContext) async {
    let alignment = await PositionSyncCheck.measure(
      context: context,
      audioTime: mediaProgress.currentTime
    )
    guard !Task.isCancelled else { return }

    if let ebookProgress = mediaProgress.ebookProgress {
      PositionSyncOffer.recordCheck(
        .toAudiobook,
        bookID: id,
        audioTime: mediaProgress.currentTime,
        ebookProgress: ebookProgress
      )
    }

    guard let alignment else {
      AppLogger.readAlong.info("Catch Up: the narration could not be placed in the ebook")
      return
    }

    guard alignment.isEbookAhead else {
      AppLogger.readAlong.info("Catch Up: the audiobook is already where you stopped reading")
      return
    }

    let ahead: String = Duration.seconds(alignment.seconds(over: context.duration))
      .formatted(.units(allowed: [.hours, .minutes], width: .wide))
    positionSyncMessage = "You've read about \(ahead) further than you've listened."
    positionSyncShownAt = mediaProgress.currentTime
  }

  override func onHistoryTapped() {
    history?.isPresented = true
  }

  override func onDownloadTapped() {
    if let localBook = item as? LocalBook {
      switch downloadState {
      case .downloading:
        downloadState = .notDownloaded
        downloadManager.cancelDownload(for: id)
      case .downloaded:
        localBook.removeDownload()
      case .notDownloaded:
        downloadState = .downloading(progress: 0)
        try? localBook.download()
      }
    } else if let episode = item as? LocalEpisode, let podcast = episode.podcast {
      switch downloadState {
      case .downloading:
        downloadState = .notDownloaded
        downloadManager.cancelDownload(for: episode.episodeID)
      case .downloaded:
        downloadManager.deleteEpisodeDownload(episodeID: episode.episodeID, podcastID: podcast.podcastID)
      case .notDownloaded:
        downloadState = .downloading(progress: 0)
        downloadManager.startDownload(episode)
      }
    }
  }
}

extension BookPlayerModel {
  func seekToTime(_ time: TimeInterval, recordHistory: Bool = true) {
    guard let player else {
      pendingSeekTime = time
      positionedAt = Date()
      moveProgress(to: time)
      AppLogger.player.debug("Player not ready, storing pending seek to \(time)s")
      return
    }

    pendingSeekTime = nil
    positionedAt = Date()
    moveProgress(to: time)

    player.seek(to: time)
    AppLogger.player.debug("Seeked to position: \(time)s")
    if player.isPlaying, let model = self.playbackProgress as? PlaybackProgressViewModel {
      model.updateProgress()
    }
    if recordHistory {
      PlaybackHistory.record(itemID: id, action: .seek, position: time)
    }
  }

  func moveProgress(to time: TimeInterval) {
    let wasFinished = mediaProgress.isFinished
    mediaProgress.currentTime = time

    if let session = sessionManager.current,
      session.libraryItemID == (podcastID ?? id),
      session.episodeID == episodeID
    {
      session.currentTime = time
      try? session.save()
    }

    guard mediaProgress.duration > 0, mediaProgress.duration.isFinite else { return }
    mediaProgress.progress = time / mediaProgress.duration

    if wasFinished, mediaProgress.remaining > 1 {
      mediaProgress.clearFinished()
      hasRecordedCompletion = false
      try? mediaProgress.save()
      syncUnfinishedProgress(currentTime: time)
    }
  }

  private func syncUnfinishedProgress(currentTime: TimeInterval) {
    let progressID: String
    if let episodeID, let podcastID {
      progressID = "\(podcastID)/\(episodeID)"
    } else {
      progressID = id
    }
    let duration =
      mediaProgress.duration.isFinite && mediaProgress.duration > 0
      ? mediaProgress.duration
      : nil
    Task {
      do {
        try await audiobookshelf.progress.update(
          bookID: progressID,
          currentTime: currentTime,
          duration: duration,
          isFinished: false
        )
      } catch {
        AppLogger.player.error("Failed to sync unfinished progress: \(error)")
      }
    }
  }

  func stopPlayer() {
    hasRecordedCompletion = true
    player?.stop()
    player = nil

    PlaybackHistory.record(itemID: id, action: .pause, position: mediaProgress.currentTime)

    volumeObservation?.invalidate()
    volumeObservation = nil

    itemObservation?.cancel()
    cancellables.removeAll()

    nowPlaying.clear()
    widgetManager.clear()
  }
}

extension BookPlayerModel {
  private var isCasting: Bool { CastPlaybackController.isConnected }

  private func setupSession(forceTranscode: Bool) async throws {
    item = try await sessionManager.ensureSession(
      itemID: podcastID ?? id,
      episodeID: episodeID,
      item: item,
      mediaProgress: mediaProgress,
      forceTranscode: forceTranscode,
      forceRemote: isCasting
    )

    if let pendingSeekTime {
      moveProgress(to: pendingSeekTime)
      sessionManager.current?.currentTime = pendingSeekTime
      self.pendingSeekTime = nil
      AppLogger.player.info("Using pending seek time: \(pendingSeekTime)s")
    }
  }

  private func syncSessionProgress() {
    guard sessionManager.current != nil, chapters?.isShuffled != true else { return }

    Task {
      do {
        try await sessionManager.syncProgress(currentTime: mediaProgress.currentTime)
      } catch {
        AppLogger.player.error("Failed to sync session progress: \(error)")
      }
    }
  }

  func closeSession() {
    Task {
      let isDownloaded = item?.isDownloaded ?? false
      try? await sessionManager.closeSession(isDownloaded: isDownloaded)
    }
  }
}

extension BookPlayerModel {
  private enum SmartRewindReason {
    case afterPause
    case onInterruption
    case sessionStart
  }

  private static let smartRewindCeiling: TimeInterval = 3600
  private static let deliberateSeekGrace: TimeInterval = 5
  private static let sessionStartMinimumPause: TimeInterval = 60

  private func smartRewindInterval(for reason: SmartRewindReason) -> TimeInterval {
    let prefs = UserPreferences.shared
    switch reason {
    case .afterPause:
      let pause = Date().timeIntervalSince(mediaProgress.lastPlayedAt)
      let threshold = prefs.smartRewindAfterPauseThreshold
      guard pause >= threshold else { return 0 }
      let min = prefs.smartRewindInterval
      let max = prefs.smartRewindMaxInterval
      guard max > 0 else { return min }
      let span = Swift.max(Self.smartRewindCeiling - threshold, 1)
      let progress = Swift.min(Swift.max((pause - threshold) / span, 0), 1)
      return min + progress * (max - min)
    case .onInterruption:
      return prefs.smartRewindOnInterruptionInterval
    case .sessionStart:
      let pause = Date().timeIntervalSince(mediaProgress.lastPlayedAt)
      guard pause >= Swift.min(prefs.smartRewindAfterPauseThreshold, Self.sessionStartMinimumPause) else { return 0 }
      return prefs.smartRewindMaxInterval
    }
  }

  private func applySmartRewind(reason: SmartRewindReason) {
    if let positionedAt, Date().timeIntervalSince(positionedAt) < Self.deliberateSeekGrace {
      self.positionedAt = nil
      AppLogger.player.debug("Smart rewind not applied - the position was chosen deliberately")
      return
    }

    guard !mediaProgress.isFinished else {
      AppLogger.player.debug("Smart rewind not applied - book is completed")
      return
    }

    let interval = smartRewindInterval(for: reason)

    guard interval > 0 else {
      AppLogger.player.debug("Smart rewind not applied - interval is 0")
      return
    }

    let currentTime = mediaProgress.currentTime
    var rewindTarget = currentTime - interval

    if userPreferences.smartRewindChapterBarrier,
      let chapters = chapters?.chapters, !chapters.isEmpty
    {
      let index = chapters.index(for: currentTime)
      let chapter = chapters[index]
      rewindTarget = max(chapter.start, rewindTarget)
      AppLogger.player.debug(
        "Smart rewind bounded by chapter '\(chapter.title)' starting at \(chapter.start)s"
      )
    }

    let newTime = max(0, rewindTarget)

    guard newTime < currentTime else {
      AppLogger.player.debug("Smart rewind not applied - playhead would not move")
      return
    }

    moveProgress(to: newTime)
    mediaProgress.lastPlayedAt = Date()

    player?.seek(to: newTime)

    AppLogger.player.info(
      "Smart rewind applied (\(String(describing: reason))): rewound \(String(format: "%.1f", currentTime - newTime))s"
    )
  }
}

extension BookPlayerModel {
  private func onLoad() {
    isLoading = true
    loadBackgroundColor()

    Task {
      observeMediaProgress()

      await loadLocalBookIfAvailable()
      await loadLocalEpisodeIfAvailable()

      do {
        try await setupSession(forceTranscode: false)

        autoDownloadIfNeeded()
      } catch {
        AppLogger.player.error("Background session fetch failed: \(error)")
      }

      guard playerManager.current === self else {
        isLoading = false
        return
      }

      await resolveMissingDuration()

      if player == nil {
        do {
          try setupAudioPlayer()
        } catch {
          AppLogger.player.error("Failed to setup player: \(error)")
          Toast(error: "Failed to setup audio player").show()
          playerManager.clearCurrent()
        }
      }

      isLoading = false
    }
  }

  private func loadBackgroundColor() {
    guard let coverURL else { return }
    Task {
      let request = ImageRequest(url: coverURL)
      guard let image = try? await ImagePipeline.shared.image(for: request),
        let palette = image.coverPalette
      else { return }
      withAnimation(.easeIn(duration: 0.5)) {
        self.backgroundColor = Color(palette.background)
        self.secondaryBackgroundColor = Color(palette.secondary)
        self.progressTint = palette.accent.map(Color.init)
      }
    }
  }

  private func setupAudioPlayer() throws {
    guard let session = sessionManager.current else {
      throw Audiobookshelf.AudiobookshelfError.networkError("No active session")
    }

    guard !session.tracks.isEmpty else {
      throw Audiobookshelf.AudiobookshelfError.networkError("No playable audio files available")
    }

    let player = AudioPlayer(mediaProgress: mediaProgress, session: session)
    self.player = player

    lastSyncedTime = mediaProgress.currentTime

    player.setQueue(for: session)
    player.volume = Float(userPreferences.volumeLevel)

    configurePlayerComponents(player: player)

    isLoading = false
    if pendingPlay {
      onPlayTapped()
    }
  }

  private func configurePlayerComponents(player: AudioPlayer) {
    setupPlayerCallbacks()

    speed = SpeedPickerSheetViewModel(player: player, mediaProgress: mediaProgress)
    volume = VolumeLevelSheetViewModel(player: player)
    equalizer = EqualizerSheetViewModel(player: player)

    if let localBook = item as? LocalBook {
      bookmarks = BookmarkViewerSheetViewModel(item: .local(localBook), initialTime: 0)
    }

    let sessionChapters = item?.orderedChapters ?? []
    let resolvedChapters: [Models.Chapter]
    if sessionChapters.isEmpty {
      resolvedChapters = [
        Models.Chapter(
          id: 0,
          start: 0,
          end: mediaProgress.duration,
          title: item?.title ?? ""
        )
      ]
      AppLogger.player.debug("No chapters in session info — using synthetic full-book chapter")
    } else {
      resolvedChapters = sessionChapters
      AppLogger.player.debug(
        "Loaded \(sessionChapters.count) chapters from play session info"
      )
    }

    chapters = ChapterPickerSheetViewModel(
      itemID: id,
      podcastID: podcastID,
      chapters: resolvedChapters,
      mediaProgress: mediaProgress,
      player: player,
      onSeek: { [weak self] time in
        self?.seekToTime(time, recordHistory: false)
      }
    )

    timer = TimerPickerSheetViewModel(itemID: id, player: player, chapters: chapters, speed: speed)

    if let playbackProgress = playbackProgress as? PlaybackProgressViewModel {
      playbackProgress.configure(
        player: player,
        chapters: chapters,
        speed: speed,
        onSeek: { [weak self] time in
          self?.seekToTime(time)
        }
      )
    }

    nowPlaying.configure(
      player: player,
      chapters: chapters,
      mediaProgress: mediaProgress
    )

    widgetManager.configure(
      player: player,
      chapters: chapters,
      mediaProgress: mediaProgress,
      playbackProgress: playbackProgress
    )

    observeSpeedChanged()
  }

  private func loadLocalBookIfAvailable() async {
    guard episodeID == nil else { return }

    do {
      if let existingItem = try LocalBook.fetch(bookID: id) {
        if existingItem.isDownloaded, existingItem.tracks.contains(where: { $0.localPath == nil }) {
          AppLogger.player.warning("Downloaded files are missing, removing download")
          downloadManager.deleteDownload(for: id)
        }
        self.item = existingItem
        AppLogger.player.debug(
          "Found existing progress: \(self.mediaProgress.currentTime)s"
        )
      }
    } catch {
      AppLogger.player.error("Failed to load local book item: \(error)")
    }
  }

  private func loadLocalEpisodeIfAvailable() async {
    guard let episodeID else { return }

    do {
      if let existingEpisode = try LocalEpisode.fetch(episodeID: episodeID) {
        self.item = existingEpisode
      }
    } catch {
      AppLogger.player.error("Failed to load local episode: \(error)")
    }
  }

  private func resolveMissingDuration() async {
    guard let session = sessionManager.current,
      session.tracks.count == 1,
      let track = session.tracks.first,
      track.duration <= 0,
      let url = session.url(for: track),
      url.isFileURL,
      let duration = try? await AVURLAsset(url: url).load(.duration).seconds,
      duration.isFinite,
      duration > 0
    else { return }

    AppLogger.player.info("Resolved missing duration from local file: \(duration)s")
    track.duration = duration

    if let localEpisode = item as? LocalEpisode, localEpisode.duration <= 0 {
      localEpisode.duration = duration
    }

    if mediaProgress.duration <= 0 {
      mediaProgress.duration = duration
    }
  }

  private func isPlayerUsingRemoteURL() -> Bool {
    player?.isUsingRemoteURLs == true
  }

  private func reloadPlayer() {
    guard let player, let session = sessionManager.current else {
      AppLogger.player.warning("Cannot reload player - missing player or session")
      return
    }

    let currentTimeSeconds = max(player.time, mediaProgress.currentTime)
    AppLogger.player.info("Reloading player at position: \(currentTimeSeconds)s")

    player.setQueue(for: session)
    player.volume = Float(userPreferences.volumeLevel)

    if pendingPlay {
      player.resume()
      pendingPlay = false
    }

    AppLogger.player.info("Restored playback position and state after reload")
  }
}

extension BookPlayerModel {
  private func startAutoDownload() {
    if let localBook = item as? LocalBook {
      try? localBook.download()
    } else if let episode = item as? LocalEpisode {
      downloadManager.startDownload(episode)
    }
  }

  private func autoDownloadIfNeeded() {
    let mode = userPreferences.autoDownloadBooks

    guard let item, !item.isDownloaded, mode != .off else { return }

    guard mode.isNetworkAllowed else {
      AppLogger.player.debug("Auto-download skipped (mode: \(mode.rawValue))")
      return
    }

    let delay = userPreferences.autoDownloadDelay
    if delay == .none {
      AppLogger.player.info("Auto-download starting (mode: \(mode.rawValue))")
      startAutoDownload()
    } else {
      AppLogger.player.info("Auto-download will start after \(delay.displayName) of listening")
    }
  }

  private func checkAutoDownloadAfterListening() {
    let mode = userPreferences.autoDownloadBooks
    let delay = userPreferences.autoDownloadDelay

    guard let item,
      !item.isDownloaded,
      mode != .off,
      delay != .none,
      !downloadManager.isDownloading(for: id),
      let session = sessionManager.current
    else { return }

    let listeningSeconds = Int(session.timeListening + session.pendingListeningTime)
    guard listeningSeconds >= delay.rawValue else { return }

    guard mode.isNetworkAllowed else { return }

    AppLogger.player.info("Auto-download starting after \(listeningSeconds)s of listening")
    startAutoDownload()
  }
}

extension BookPlayerModel {
  private func observeSpeedChanged() {
    withObservationTracking {
      _ = speed.value
    } onChange: { [weak self] in
      guard let self else { return }

      RunLoop.main.perform {
        (self.playbackProgress as? PlaybackProgressViewModel)?.updateProgress()
        self.observeSpeedChanged()
      }
    }
  }

  private func setupHistory() {
    history = PlaybackHistorySheetViewModel(
      itemID: id,
      title: title
    ) { [weak self] time in
      self?.seekToTime(time)
    }
  }

  private func observeMediaProgress() {
    withObservationTracking {
      _ = mediaProgress.currentTime
    } onChange: { [weak self] in
      guard let self else { return }

      RunLoop.main.perform {
        if !self.isPlaying, let player = self.player, !player.isPositioned(at: self.mediaProgress.currentTime) {
          player.seek(to: self.mediaProgress.currentTime)
        }
        self.observeMediaProgress()
      }
    }
  }

  private func setupPlayerCallbacks() {
    guard let player else { return }

    player.events
      .sink { [weak self] event in
        guard let self else { return }
        switch event {
        case .timeUpdate(let globalTime):
          self.onTimeChanged(globalTime)

        case .stateChanged(let newState):
          switch newState {
          case .playing:
            self.handlePlaybackStateChange(true)
            self.isLoading = false
            (self.timer as? TimerPickerSheetViewModel)?.resumeLiveActivityIfNeeded()
          case .paused, .stopped:
            self.handlePlaybackStateChange(false)
            self.isLoading = false
            (self.timer as? TimerPickerSheetViewModel)?.pauseLiveActivityIfNeeded()
          case .buffering:
            self.isLoading = true
          case .ready:
            self.isLoading = false
            if self.pendingPlay {
              self.onPlayTapped()
            }
          case .error:
            self.isLoading = false
          }
          self.nowPlaying.update()
          self.widgetManager.update()

        case .stalled:
          AppLogger.player.warning("Playback stalled, pausing")
          self.isLoading = false
          player.pause()

        case .error(let error):
          AppLogger.player.error("Player error: \(error?.localizedDescription ?? "Unknown")")
          self.isLoading = false
          if self.isCasting {
            player.pause()
            Toast(error: "Couldn't play on the Cast device.").show()
          } else {
            self.handleStreamFailure(error: error)
          }

        case .castSessionChanged:
          self.pendingPlay = self.isPlaying
          Task {
            guard self.playerManager.current === self else { return }
            do {
              try await self.setupSession(forceTranscode: false)
              self.reloadPlayer()
            } catch {
              AppLogger.player.error("Failed to switch session for Cast: \(error)")
              player.pause()
              Toast(error: "Couldn't play on the Cast device.").show()
            }
          }

        case .finished:
          self.isLoading = false
          if self.mediaProgress.duration > 0 {
            self.mediaProgress.currentTime = self.mediaProgress.duration
          }
          self.recordBookCompletionIfNeeded(autoPlayNext: true)
          player.pause()

        case .seek, .rateChanged:
          break
        }
      }
      .store(in: &cancellables)

    setupInterruptionObservers()
  }

  private func setupInterruptionObservers() {
    guard volumeObservation == nil else { return }

    NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
      .receive(on: DispatchQueue.main)
      .sink { [weak self] notification in
        self?.handleAudioInterruption(notification)
      }
      .store(in: &cancellables)

    NotificationCenter.default.publisher(for: AVAudioSession.mediaServicesWereResetNotification)
      .debounce(for: .milliseconds(500), scheduler: DispatchQueue.main)
      .sink { [weak self] _ in
        self?.handleMediaServicesReset()
      }
      .store(in: &cancellables)

    NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)
      .receive(on: DispatchQueue.main)
      .sink { [weak self] notification in
        self?.handleRouteChange(notification)
      }
      .store(in: &cancellables)

    NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)
      .sink { [weak self] _ in
        self?.positionSyncCheck?.cancel()
      }
      .store(in: &cancellables)

    volumeObservation = audioSession.observe(\.outputVolume, options: [.old, .new]) { [weak self] _, change in
      guard let self, let old = change.oldValue, let new = change.newValue else { return }
      self.handleVolumeChange(from: old, to: new)
    }
  }

  private func onTimeChanged(_ globalTime: TimeInterval) {
    if recoveryAttempts > 0, !isRecovering, globalTime - recoveredPosition > 60 {
      recoveryAttempts = 0
    }

    if globalTime > 0 || self.mediaProgress.currentTime == 0 {
      if abs(self.mediaProgress.currentTime - globalTime) > 5 {
        AppLogger.player.debug(
          "onTimeChanged overwrite: mediaProgress.currentTime=\(self.mediaProgress.currentTime) -> globalTime=\(globalTime) isPlaying=\(self.isPlaying)"
        )
      }
      self.mediaProgress.currentTime = globalTime
    }

    if abs(globalTime - lastSyncedTime) >= 10 {
      lastSyncedTime = globalTime
      self.updateMediaProgress()
      self.checkAutoDownloadAfterListening()
      self.dismissPositionSyncIfListeningOn(at: globalTime)

      if UserPreferences.shared.lockScreenShowRemainingInTitle {
        self.nowPlaying.update()
      }
    }
  }
}

extension BookPlayerModel {
  private func setupDownloadStateBinding() {
    let id = id
    let isEpisode = episodeID != nil

    downloadManager.$downloadStates
      .receive(on: DispatchQueue.main)
      .map { states in
        states[id] ?? .notDownloaded
      }
      .sink { [weak self] downloadState in
        self?.downloadState = downloadState
      }
      .store(in: &cancellables)

    itemObservation = Task { [weak self] in
      if isEpisode {
        for await episode in LocalEpisode.observe(where: \.episodeID, equals: id) {
          await self?.onItemUpdated(episode)
        }
      } else {
        for await book in LocalBook.observe(where: \.bookID, equals: id) {
          await self?.onItemUpdated(book)
        }
      }
    }
  }

  private func onItemUpdated(_ updatedItem: (any PlayableItem)?) async {
    guard !Task.isCancelled, let updatedItem else { return }

    item = updatedItem

    if updatedItem.isDownloaded, !isCasting, isPlayerUsingRemoteURL() {
      AppLogger.player.info("Download completed, refreshing player to use local files")
      try? await setupSession(forceTranscode: false)
      reloadPlayer()
    }
  }
}

extension BookPlayerModel {
  private func handleAudioInterruption(_ notification: Notification) {
    guard let userInfo = notification.userInfo,
      let typeValue = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
      let type = AVAudioSession.InterruptionType(rawValue: typeValue)
    else {
      return
    }

    switch type {
    case .began:
      AppLogger.player.info("Audio interruption began")
      let reasonValue = userInfo[AVAudioSessionInterruptionReasonKey] as? UInt
      let reason = reasonValue.flatMap(AVAudioSession.InterruptionReason.init(rawValue:))
      interruption = isPlaying ? (Date(), reason == .routeDisconnected) : nil

    case .ended:
      guard !isCasting else {
        interruption = nil
        return
      }
      guard sessionManager.current != nil else {
        AppLogger.player.info("Audio interruption ended - not resuming (no active session)")
        interruption = nil
        return
      }

      let optionsValue = userInfo[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
      let shouldResume = AVAudioSession.InterruptionOptions(rawValue: optionsValue).contains(.shouldResume)

      if let interruption, !interruption.wasRouteDisconnect,
        shouldResume
          || (Date().timeIntervalSince(interruption.beganAt) < 60 * 5
            && !audioSession.secondaryAudioShouldBeSilencedHint)
      {
        AppLogger.player.info("Audio interruption ended - resuming playback")
        self.interruption = nil
        applySmartRewind(reason: .onInterruption)
        player?.resume()
      } else {
        AppLogger.player.info("Audio interruption ended - not resuming")
        interruption = nil
      }

    @unknown default:
      break
    }
  }

  private func handleRouteChange(_ notification: Notification) {
    guard !isCasting else { return }
    guard let userInfo = notification.userInfo,
      let reasonValue = userInfo[AVAudioSessionRouteChangeReasonKey] as? UInt,
      let reason = AVAudioSession.RouteChangeReason(rawValue: reasonValue)
    else {
      return
    }

    switch reason {
    case .oldDeviceUnavailable:
      AppLogger.player.info("Audio route changed (old device unavailable) - pausing")
      onPauseTapped()

    case .newDeviceAvailable, .override:
      guard isPlaying, interruption == nil, sessionManager.current != nil else { return }
      AppLogger.player.info("Audio route changed (\(reason.rawValue)) - re-activating session")
      player?.resume()

    default:
      break
    }
  }

  private func handleMediaServicesReset() {
    AppLogger.player.warning(
      "Media services were reset - recreating player and audio session"
    )

    let wasPlaying = isPlaying
    player?.stop()
    player = nil

    do {
      try setupAudioPlayer()
      if wasPlaying {
        onPlayTapped()
      }
    } catch {
      AppLogger.player.error("Failed to recreate player after media services reset: \(error)")
      Toast(error: "Playback failed, please try again").show()
    }
  }

  private func handleVolumeChange(from old: Float, to new: Float) {
    guard !isCasting else { return }
    guard userPreferences.pauseAtZeroVolume, new == 0, old > 0 else { return }
    AppLogger.player.info("Volume dropped to 0 - pausing playback")
    onPauseTapped()
  }
}

extension BookPlayerModel {
  private func updateMediaProgress() {
    Task { @MainActor in
      do {
        if isPlaying, sessionManager.current == nil {
          AppLogger.player.warning("Playback active with no session - recreating session")
          Task {
            do {
              try await setupSession(forceTranscode: false)
              if let player, isPlayerUsingRemoteURL() {
                moveProgress(to: player.time)
                reloadPlayer()
              }
            } catch {
              AppLogger.player.error("Failed to recreate session: \(error)")
            }
          }
          return
        }

        if isPlaying, let lastTime = lastPlaybackAt {
          let timeListened = Date().timeIntervalSince(lastTime)
          sessionManager.current?.pendingListeningTime += timeListened
          lastPlaybackAt = Date()
        }

        mediaProgress.lastPlayedAt = Date()
        mediaProgress.lastUpdate = Date()
        mediaProgress.playbackSpeed = speed.value
        if mediaProgress.duration > 0, mediaProgress.duration.isFinite {
          mediaProgress.progress = mediaProgress.currentTime / mediaProgress.duration
          if mediaProgress.isFinished, mediaProgress.remaining > 1 {
            mediaProgress.clearFinished()
            hasRecordedCompletion = false
            syncUnfinishedProgress(currentTime: mediaProgress.currentTime)
          }
        }
        updateNarrationProgress()
        try mediaProgress.save()

        syncSessionProgress()
      } catch {
        AppLogger.player.error("Failed to update playback progress: \(error)")
        Toast(error: "Failed to update playback progress").show()
      }

      nowPlaying.update()
    }
  }

  private func handlePlaybackStateChange(_ isNowPlaying: Bool) {
    AppLogger.player.debug(
      "🎵 handlePlaybackStateChange: isNowPlaying=\(isNowPlaying), current isPlaying=\(isPlaying)"
    )

    let now = Date()

    if isNowPlaying && !isPlaying {
      AppLogger.player.debug("🎵 State: Starting playback")
      PlaybackHistory.record(itemID: id, action: .play, position: mediaProgress.currentTime)
      lastPlaybackAt = now
      mediaProgress.lastPlayedAt = Date()
      sessionManager.notifyPlaybackStarted()
    } else if !isNowPlaying && isPlaying {
      AppLogger.player.debug("🎵 State: Stopping playback")
      if let player {
        mediaProgress.currentTime = max(player.time, mediaProgress.currentTime)
      }
      PlaybackHistory.record(itemID: id, action: .pause, position: mediaProgress.currentTime)
      if let lastPlaybackAt {
        let timeListened = now.timeIntervalSince(lastPlaybackAt)
        sessionManager.current?.pendingListeningTime += timeListened
        mediaProgress.lastPlayedAt = Date()
        syncSessionProgress()
      }
      lastPlaybackAt = nil

      if mediaProgress.duration > 0 {
        mediaProgress.progress = mediaProgress.currentTime / mediaProgress.duration
      }

      recordBookCompletionIfNeeded(autoPlayNext: false)
      sessionManager.notifyPlaybackStopped()
    } else {
      AppLogger.player.debug(
        "🎵 State: No change (isNowPlaying=\(isNowPlaying), isPlaying=\(isPlaying))"
      )
    }

    try? mediaProgress.save()

    isPlaying = isNowPlaying
  }

  private func recordBookCompletionIfNeeded(autoPlayNext: Bool) {
    guard
      !hasRecordedCompletion,
      !mediaProgress.isFinished,
      chapters?.isShuffled != true,
      mediaProgress.duration > 0,
      mediaProgress.remaining <= 60
    else { return }

    if let chapters, chapters.repeatMode != .off {
      if autoPlayNext { repeatItem() }
      return
    }

    hasRecordedCompletion = true
    mediaProgress.currentTime = mediaProgress.duration
    if let session = sessionManager.current {
      session.currentTime = mediaProgress.duration
      session.updatedAt = Date()
      session.pendingListeningTime = max(session.pendingListeningTime, 1)
      try? session.save()
    }

    if let localBook = item as? LocalBook {
      Task {
        do {
          try await localBook.markAsFinished()
        } catch {
          AppLogger.player.error("Failed to mark book as finished: \(error)")
        }
      }
    } else if let episodeID, let podcastID {
      Task {
        do {
          try MediaProgress.markAsFinished(for: episodeID)
          let episodeProgressID = "\(podcastID)/\(episodeID)"
          try await audiobookshelf.progress.markAsFinished(bookID: episodeProgressID)
        } catch {
          AppLogger.player.error("Failed to mark episode as finished: \(error)")
        }
      }
    }

    ReviewRequestManager.shared.recordBookCompletion()
    let handOffToNextItem = (timer as? TimerPickerSheetViewModel)?.handOffToNextItem() ?? true
    playerManager.playNext(autoPlay: autoPlayNext && handOffToNextItem)
  }

  private func repeatItem() {
    guard let player else { return }
    AppLogger.player.debug("🔁 Repeat enabled — restarting book from start")
    mediaProgress.currentTime = 0
    mediaProgress.progress = 0
    chapters?.currentIndex = 0
    Task { @MainActor in
      player.seek(to: 0)
      player.resume()
    }
  }
}

extension BookPlayerModel {
  private func handleStreamFailure(error: Error?) {
    if isConnectivityError(error) {
      AppLogger.player.warning("Connectivity error, pausing playback")
      player?.pause()
      Toast(error: "No connection. Try again when you're back online.").show()
      return
    }

    guard !isRecovering else {
      AppLogger.player.debug("Already recovering, skipping duplicate recovery attempt")
      return
    }

    guard recoveryAttempts < maxRecoveryAttempts else {
      AppLogger.player.warning("Max recovery attempts reached, giving up")
      let errorMessage = error?.localizedDescription ?? "Stream unavailable"
      Toast(error: "Playback failed: \(errorMessage)").show()
      playerManager.clearCurrent()
      return
    }

    guard item?.isDownloaded != true else {
      AppLogger.player.debug("Book is downloaded, cannot recover from stream failure")
      return
    }

    isRecovering = true

    AppLogger.player.warning(
      "Stream failure detected (attempt \(self.recoveryAttempts)/\(self.maxRecoveryAttempts))"
    )

    Task {
      await recoverSession()
    }
  }

  private func isConnectivityError(_ error: Error?) -> Bool {
    guard let urlError = error as? URLError else {
      guard let nsError = error as NSError? else { return false }
      return nsError.domain == NSURLErrorDomain
        && [
          NSURLErrorNotConnectedToInternet,
          NSURLErrorNetworkConnectionLost,
          NSURLErrorTimedOut,
          NSURLErrorCannotFindHost,
          NSURLErrorCannotConnectToHost,
          NSURLErrorDNSLookupFailed,
        ].contains(nsError.code)
    }
    return [
      .notConnectedToInternet,
      .networkConnectionLost,
      .timedOut,
      .cannotFindHost,
      .cannotConnectToHost,
      .dnsLookupFailed,
    ].contains(urlError.code)
  }

  private func recoverSession() async {
    guard player != nil else {
      isRecovering = false
      return
    }

    recoveryAttempts += 1

    let isDownloaded = item?.isDownloaded ?? false

    player?.pause()
    isLoading = true

    if !isDownloaded {
      Toast(message: "Reconnecting...").show()
    }

    let delay = min(pow(2.0, Double(recoveryAttempts - 1)), 8.0)
    if delay > 0 && isRecovering {
      try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
    }

    guard playerManager.current === self else {
      isLoading = false
      isRecovering = false
      return
    }

    do {
      if !isDownloaded, recoveryAttempts > 1 {
        sessionManager.clearSession()
      }
      try await setupSession(forceTranscode: recoveryAttempts > 2)

      if !isDownloaded {
        reloadPlayer()
        Toast(message: "Reconnected").show()
      } else {
        AppLogger.player.debug("Session recreated for downloaded book (for progress sync)")
      }

      recoveredPosition = mediaProgress.currentTime
      isLoading = false
      isRecovering = false
    } catch {
      AppLogger.player.error("Failed to recover session: \(error)")

      isLoading = false
      isRecovering = false

      guard playerManager.current === self else { return }

      if recoveryAttempts < maxRecoveryAttempts && !isDownloaded {
        handleStreamFailure(error: error)
      } else {
        Toast(error: "Unable to reconnect. Please try again later.").show()
        playerManager.clearCurrent()
      }
    }
  }
}
