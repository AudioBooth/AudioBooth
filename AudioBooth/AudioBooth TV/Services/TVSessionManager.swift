import API
import Combine
import Foundation
import Logging
import Models

final class TVSessionManager {
  static let shared = TVSessionManager()

  private let audiobookshelf = Audiobookshelf.shared
  var current: PlaybackSession?
  private var lastSyncAt = Date.distantPast
  private let inactivityTimeout: TimeInterval = 10 * 60
  private var inactivityTask: Task<Void, Never>?

  private init() {}

  func ensureSession(
    itemID: String,
    mediaProgress: MediaProgress
  ) async throws -> any PlayableItem {
    if let current, current.libraryItemID != itemID {
      self.current = nil
    }

    let playSession = try await audiobookshelf.sessions.start(
      itemID: itemID,
      sessionType: .player,
      timeout: 30
    )

    guard let session = Session(from: playSession) else {
      throw SessionError.failedToCreateSession
    }

    let updatedItem: any PlayableItem
    switch playSession.libraryItem {
    case .book(let book):
      let localBook = LocalBook(from: book)
      try? localBook.save()
      updatedItem = localBook
    case .podcast:
      throw SessionError.failedToCreateSession
    }

    if playSession.currentTime > mediaProgress.currentTime {
      mediaProgress.currentTime = playSession.currentTime
    }

    let playbackSession = PlaybackSession(
      id: session.id,
      libraryItemID: itemID,
      startTime: mediaProgress.currentTime,
      currentTime: mediaProgress.currentTime,
      duration: updatedItem.duration,
      baseURL: session.url,
      displayTitle: updatedItem.title,
      displayAuthor: updatedItem.details
    )
    try playbackSession.save()
    current = playbackSession

    return updatedItem
  }

  func syncProgress(currentTime: TimeInterval) async {
    guard let session = current else { return }

    session.currentTime = currentTime
    session.updatedAt = Date()
    try? session.save()

    guard session.pendingListeningTime >= 20,
      Date.now.timeIntervalSince(lastSyncAt) >= 10
    else { return }

    lastSyncAt = Date.now

    if session.isRemote {
      do {
        try await audiobookshelf.sessions.sync(
          session.id,
          timeListened: session.pendingListeningTime,
          currentTime: session.currentTime
        )
        session.timeListening += session.pendingListeningTime
        session.pendingListeningTime = 0
        try session.save()
      } catch {
        AppLogger.session.error("Failed to sync session: \(error)")
      }
    }
  }

  func closeSession() async {
    guard let session = current else { return }

    if session.isRemote && session.pendingListeningTime > 0 {
      try? await audiobookshelf.sessions.sync(
        session.id,
        timeListened: session.pendingListeningTime,
        currentTime: session.currentTime
      )
      session.timeListening += session.pendingListeningTime
      session.pendingListeningTime = 0
      try? session.save()
    }

    if session.isRemote {
      try? await audiobookshelf.sessions.close(session.id)
    }

    current = nil
  }

  func notifyPlaybackStopped() {
    inactivityTask?.cancel()
    inactivityTask = Task {
      do {
        try await Task.sleep(for: .seconds(inactivityTimeout))
        guard !Task.isCancelled else { return }
        AppLogger.session.info("Inactivity timeout reached - closing session")
        await closeSession()
      } catch {}
    }
  }

  func notifyPlaybackStarted() {
    inactivityTask?.cancel()
    inactivityTask = nil
  }

  enum SessionError: Error {
    case failedToCreateSession
  }
}
