import API
import Foundation
import Logging
import Models

final class PodcastEpisodeContextMenuModel: PodcastEpisodeContextMenu.Model {
  private let episodeID: String
  private let podcastID: String
  private let podcastTitle: String
  private let podcastAuthor: String?
  private let coverURL: URL?
  private let episodeTitle: String
  private let episodeDuration: Double?
  private let episodeSize: Int64?
  private let apiEpisode: PodcastEpisode?

  private let playerManager = PlayerManager.shared
  private let downloadManager = DownloadManager.shared
  var onProgressChanged: (() -> Void)?

  init(
    episodeID: String,
    podcastID: String,
    podcastTitle: String,
    podcastAuthor: String?,
    coverURL: URL?,
    episodeTitle: String,
    episodeDuration: Double?,
    episodeSize: Int64?,
    isCompleted: Bool,
    progress: Double,
    apiEpisode: PodcastEpisode? = nil
  ) {
    self.episodeID = episodeID
    self.podcastID = podcastID
    self.podcastTitle = podcastTitle
    self.podcastAuthor = podcastAuthor
    self.coverURL = coverURL
    self.episodeTitle = episodeTitle
    self.episodeDuration = episodeDuration
    self.episodeSize = episodeSize
    self.apiEpisode = apiEpisode

    let downloadState = DownloadManager.shared.downloadStates[episodeID] ?? .notDownloaded

    var actions: PodcastEpisodeContextMenu.Model.Actions = [.addToPlaylist]
    if progress > 0 { actions.insert(.resetProgress) }
    if !isCompleted { actions.insert(.markAsFinished) }

    let isCurrentEpisode = PlayerManager.shared.current?.id == episodeID
    if !isCurrentEpisode {
      let isInQueue = PlayerManager.shared.queue.contains { $0.bookID == episodeID }
      actions.insert(isInQueue ? .removeFromQueue : .addToQueue)
    }

    if Self.canDownloadToWatch(episodeID: episodeID) { actions.insert(.downloadToWatch) }

    super.init(downloadState: downloadState, actions: actions)
  }

  override func onAppear() {
    downloadState = downloadManager.downloadStates[episodeID] ?? .notDownloaded

    let progress = MediaProgress.progress(for: episodeID)
    let isCompleted = progress >= 1.0

    var updatedActions: PodcastEpisodeContextMenu.Model.Actions = [.addToPlaylist]
    if progress > 0 { updatedActions.insert(.resetProgress) }
    if !isCompleted { updatedActions.insert(.markAsFinished) }

    let isCurrentEpisode = playerManager.current?.id == episodeID
    if !isCurrentEpisode {
      let isInQueue = playerManager.queue.contains { $0.bookID == episodeID }
      updatedActions.insert(isInQueue ? .removeFromQueue : .addToQueue)
    }

    if Self.canDownloadToWatch(episodeID: episodeID) { updatedActions.insert(.downloadToWatch) }

    actions = updatedActions
  }

  private static func canDownloadToWatch(episodeID: String) -> Bool {
    let watchConnectivityManager = WatchConnectivityManager.shared
    return Audiobookshelf.shared.authentication.server?.permissions?.download == true
      && watchConnectivityManager.canDownloadToWatch
      && !watchConnectivityManager.watchDownloadedBookIDs.contains(episodeID)
  }

  override func onPlayTapped() {
    if playerManager.current?.id == episodeID {
      playerManager.showFullPlayer()
      if let currentPlayer = playerManager.current as? BookPlayerModel, !currentPlayer.isPlaying {
        currentPlayer.onPlayTapped()
      }
      return
    }

    if let localEpisode = try? LocalEpisode.fetch(episodeID: episodeID) {
      let restarted = playerManager.restartIfFinished(episodeID, podcastID: podcastID)
      playerManager.setCurrent(localEpisode)
      if restarted, let currentPlayer = playerManager.current as? BookPlayerModel {
        currentPlayer.seekToTime(0)
      }
      playerManager.play()
    } else if let apiEpisode {
      let restarted = playerManager.restartIfFinished(episodeID, podcastID: podcastID)
      playerManager.setCurrent(
        episode: apiEpisode,
        podcastID: podcastID,
        podcastTitle: podcastTitle,
        podcastAuthor: podcastAuthor,
        coverURL: coverURL
      )
      if restarted, let currentPlayer = playerManager.current as? BookPlayerModel {
        currentPlayer.seekToTime(0)
      }
      playerManager.play()
    }
  }

  override func onAddToQueueTapped() {
    let durationText: String? = episodeDuration.map {
      Duration.seconds($0).formatted(.units(allowed: [.hours, .minutes], width: .narrow))
    }
    playerManager.addToQueue(
      QueueItem(
        bookID: episodeID,
        title: episodeTitle,
        details: durationText,
        coverURL: coverURL,
        podcastID: podcastID
      )
    )
    actions.remove(.addToQueue)
    actions.insert(.removeFromQueue)
  }

  override func onRemoveFromQueueTapped() {
    playerManager.removeFromQueue(bookID: episodeID)
    actions.remove(.removeFromQueue)
    actions.insert(.addToQueue)
  }

  override func onDownloadTapped() {
    let size = episodeSize ?? 0

    Task {
      let canDownload = await StorageManager.shared.canDownload(additionalBytes: size)
      guard canDownload else {
        Toast(error: "Storage limit reached").show()
        return
      }
      if let apiEpisode {
        downloadManager.startDownload(apiEpisode, podcastID: podcastID, coverURL: coverURL)
      } else if let localEpisode = try? LocalEpisode.fetch(episodeID: episodeID) {
        downloadManager.startDownload(localEpisode)
      }
    }
  }

  override func onCancelDownloadTapped() {
    downloadManager.cancelDownload(for: episodeID)
  }

  override func onRemoveDownloadTapped() {
    downloadManager.deleteEpisodeDownload(episodeID: episodeID, podcastID: podcastID)
  }

  override func onDownloadToWatchTapped() {
    WatchConnectivityManager.shared.requestWatchDownload(bookID: episodeID, podcastID: podcastID)
    actions.remove(.downloadToWatch)
  }

  override func onMarkAsFinishedTapped() {
    let episodeProgressID = "\(podcastID)/\(episodeID)"
    Task {
      do {
        try MediaProgress.markAsFinished(for: episodeID)
        try await Audiobookshelf.shared.progress.markAsFinished(bookID: episodeProgressID)
        actions.remove(.markAsFinished)
        actions.insert(.resetProgress)
        onProgressChanged?()
      } catch {
        AppLogger.viewModel.error("Failed to mark episode as finished: \(error)")
      }
    }
  }

  override func onAddToPlaylistTapped() {
    collectionSelector = CollectionSelectorSheetModel(
      bookID: podcastID,
      episodeID: episodeID,
      mode: .playlists
    )
  }

  override func onResetProgressTapped() {
    let episodeProgressID = "\(podcastID)/\(episodeID)"
    Task {
      do {
        let progress = try MediaProgress.fetch(bookID: episodeID)
        if let progressID = progress?.id {
          try await Audiobookshelf.shared.progress.reset(progressID: progressID)
        } else if let apiProgress = try await Audiobookshelf.shared.progress.fetch(bookID: episodeProgressID) {
          try await Audiobookshelf.shared.progress.reset(progressID: apiProgress.id)
        }
        if let progress {
          try playerManager.resetProgress(progress)
        }
        actions.remove(.resetProgress)
        actions.insert(.markAsFinished)
        onProgressChanged?()
      } catch {
        AppLogger.viewModel.error("Failed to reset episode progress: \(error)")
      }
    }
  }
}
