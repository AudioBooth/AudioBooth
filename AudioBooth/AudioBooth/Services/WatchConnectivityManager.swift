import API
import Combine
import Foundation
import Logging
import Models
import Nuke
import UIKit
import WatchConnectivity

final class WatchConnectivityManager: NSObject, ObservableObject {
  static let shared = WatchConnectivityManager()

  private var session: WCSession?
  private var context: [String: Any] = [:]
  private var pendingLocalSessions: [String: [String: Any]] = [:]
  private var localSessionSyncTask: Task<Bool, Never>?
  private var lastQueuedDownloadsRefresh: Date?
  private var lastComplicationTransfer: (savedAt: Date, currentTime: Double, rate: Float)?
  private var rateTransferTask: Task<Void, Never>?

  private var syncedLocalSessions: [String: Double] {
    didSet { UserDefaults.standard.set(syncedLocalSessions, forKey: Keys.syncedLocalSessions) }
  }

  private enum Keys {
    static let watchDownloadedBookIDs = "watch_downloaded_book_ids"
    static let watchQueuedBookIDs = "watch_queued_book_ids"
    static let watchEpisodePodcastIDs = "watch_episode_podcast_ids"
    static let syncedLocalSessions = "synced_local_sessions"
    static let copiedFiles = "watch_copied_files"
  }

  @Published private(set) var watchDownloadedBookIDs: [String] {
    didSet { UserDefaults.standard.set(watchDownloadedBookIDs, forKey: Keys.watchDownloadedBookIDs) }
  }

  @Published private(set) var watchQueuedBookIDs: [String] {
    didSet { UserDefaults.standard.set(watchQueuedBookIDs, forKey: Keys.watchQueuedBookIDs) }
  }

  private var watchEpisodePodcastIDs: [String: String] {
    didSet { UserDefaults.standard.set(watchEpisodePodcastIDs, forKey: Keys.watchEpisodePodcastIDs) }
  }

  private var copiedFiles: [String] {
    didSet { UserDefaults.standard.set(copiedFiles, forKey: Keys.copiedFiles) }
  }

  private var copyRetries = 0

  @Published private(set) var canDownloadToWatch = false

  private override init() {
    syncedLocalSessions =
      UserDefaults.standard.dictionary(forKey: Keys.syncedLocalSessions) as? [String: Double] ?? [:]
    watchDownloadedBookIDs = UserDefaults.standard.stringArray(forKey: Keys.watchDownloadedBookIDs) ?? []
    watchQueuedBookIDs = UserDefaults.standard.stringArray(forKey: Keys.watchQueuedBookIDs) ?? []
    watchEpisodePodcastIDs =
      UserDefaults.standard.dictionary(forKey: Keys.watchEpisodePodcastIDs) as? [String: String] ?? [:]
    copiedFiles = UserDefaults.standard.stringArray(forKey: Keys.copiedFiles) ?? []
    super.init()

    context["syncedLocalSessions"] = syncedLocalSessions

    if WCSession.isSupported() {
      session = WCSession.default
      session?.delegate = self
      session?.activate()
    }
  }

  static var watchDeviceID: String {
    SessionService.deviceID + "-watch"
  }

  func syncProgress(_ bookID: String, chapterProgress: Double? = nil, isPlaying: Bool = false) {
    guard let current = try? MediaProgress.fetch(bookID: bookID) else { return }

    var progress = context["progress"] as? [String: Double] ?? [:]
    progress[bookID] = current.currentTime

    var progressUpdatedAt = context["progressUpdatedAt"] as? [String: Double] ?? [:]
    progressUpdatedAt[bookID] = current.lastUpdate.timeIntervalSince1970

    context["progress"] = progress
    context["progressUpdatedAt"] = progressUpdatedAt

    if let chapterProgress {
      context["chapterProgress"] = chapterProgress
    } else {
      context.removeValue(forKey: "chapterProgress")
    }

    let wasPlaying = isPhonePlaying
    context["nowPlaying"] = [
      "bookID": bookID,
      "currentTime": current.currentTime,
      "isPlaying": isPlaying,
      "savedAt": Date().timeIntervalSince1970,
    ]

    updateContext()

    if wasPlaying != isPlaying {
      transferComplicationUpdate()
    } else if isPlaying, needsComplicationRefresh(currentTime: current.currentTime) {
      transferComplicationUpdate()
    } else if isPlaying, (context["playbackRate"] as? Float) != lastComplicationTransfer?.rate {
      scheduleRateTransfer()
    }
  }

  func syncContinueListening(_ entities: Personalized.Section.Entities) {
    switch entities {
    case .books(let books):
      syncContinueListening(books: books)
    case .episodes(let podcasts):
      syncContinueListening(episodes: podcasts)
    default:
      break
    }
  }

  func syncContinueListening(books: [Book] = [], episodes: [Podcast] = []) {
    let allProgress = (try? MediaProgress.fetchAll()) ?? []
    let progressByBookID = Dictionary(
      allProgress.map { ($0.bookID, $0) },
      uniquingKeysWith: { first, _ in first }
    )

    let items = books.map(watchBookItem) + watchEpisodeItems(episodes)
    let continueListening = Array(items.prefix(5))

    var progress: [String: Double] = [:]
    var progressUpdatedAt: [String: Double] = [:]
    for id in continueListening.compactMap({ $0["id"] as? String }) + watchDownloadedBookIDs {
      guard let mediaProgress = progressByBookID[id] else { continue }
      progress[id] = mediaProgress.currentTime
      progressUpdatedAt[id] = mediaProgress.lastUpdate.timeIntervalSince1970
    }

    context["continueListening"] = continueListening
    context["progress"] = progress
    context["progressUpdatedAt"] = progressUpdatedAt
    updateContext()

    AppLogger.watchConnectivity.info(
      "Synced \(continueListening.count) continue listening books"
    )
  }

  private func refreshContinueListening() {
    Task {
      do {
        let personalized = try await Audiobookshelf.shared.libraries.fetchPersonalized()

        for section in personalized.sections {
          if section.id == "continue-listening" {
            syncContinueListening(section.entities)
            AppLogger.watchConnectivity.info("Refreshed continue listening from server on watch request")
            break
          }
        }
      } catch {
        AppLogger.watchConnectivity.error("Failed to fetch personalized data for watch refresh: \(error)")
      }
    }
  }

  private func refreshProgress() {
    let continueListening = context["continueListening"] as? [[String: Any]] ?? []
    var progress: [String: Double] = [:]
    var progressUpdatedAt: [String: Double] = [:]

    let allProgress = (try? MediaProgress.fetchAll()) ?? []
    let progressByBookID = Dictionary(
      allProgress.map { ($0.bookID, $0) },
      uniquingKeysWith: { first, _ in first }
    )

    var bookIDs = continueListening.compactMap { $0["id"] as? String }
    bookIDs.append(contentsOf: watchDownloadedBookIDs)
    if let currentID = PlayerManager.shared.current?.id {
      bookIDs.append(currentID)
    }

    for bookID in bookIDs {
      guard let mediaProgress = progressByBookID[bookID] else { continue }
      progress[bookID] = mediaProgress.currentTime
      progressUpdatedAt[bookID] = mediaProgress.lastUpdate.timeIntervalSince1970
    }

    context["progress"] = progress
    context["progressUpdatedAt"] = progressUpdatedAt
    updateContext()
  }

  func updateContext() {
    guard let session, session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else {
      return
    }
    context["connection"] = watchConnection()
    context["skipForwardInterval"] = UserPreferences.shared.skipForwardInterval
    context["skipBackwardInterval"] = UserPreferences.shared.skipBackwardInterval
    context["keepCurrentBook"] = UserPreferences.shared.keepCurrentBookOnWatch
    context["copyingBook"] = (session.outstandingFileTransfers.first?.file.metadata?["book"] as? [String: Any])?
      .merging(["chapters": [], "tracks": []]) { $1 }
    do {
      try session.updateApplicationContext(context)
    } catch {
      AppLogger.watchConnectivity.error(
        "Failed to sync context to watch: \(error)"
      )
    }
  }

  private var currentBookID: String? {
    (context["currentBook"] as? [String: Any])?["id"] as? String
  }

  private var isPhonePlaying: Bool {
    (context["nowPlaying"] as? [String: Any])?["isPlaying"] as? Bool ?? false
  }

  private func needsComplicationRefresh(currentTime: Double) -> Bool {
    guard let lastComplicationTransfer else { return true }

    let elapsed = Date().timeIntervalSince(lastComplicationTransfer.savedAt)
    let expectedTime = lastComplicationTransfer.currentTime + elapsed * Double(lastComplicationTransfer.rate)
    return elapsed > 30 * 60 || abs(currentTime - expectedTime) > 60
  }

  private func scheduleRateTransfer() {
    rateTransferTask?.cancel()
    rateTransferTask = Task {
      try? await Task.sleep(for: .seconds(2))
      guard !Task.isCancelled else { return }
      transferComplicationUpdate()
    }
  }

  private func transferComplicationUpdate() {
    rateTransferTask?.cancel()

    guard let session, session.activationState == .activated, session.isComplicationEnabled else { return }

    var userInfo: [String: Any] = ["command": "complication"]
    userInfo["nowPlaying"] = context["nowPlaying"]
    userInfo["currentBook"] = context["currentBook"]
    userInfo["playbackRate"] = context["playbackRate"]
    userInfo["progress"] = context["progress"]
    userInfo["progressUpdatedAt"] = context["progressUpdatedAt"]
    session.transferCurrentComplicationUserInfo(userInfo)

    if let nowPlaying = context["nowPlaying"] as? [String: Any],
      let savedAt = nowPlaying["savedAt"] as? Double,
      let currentTime = nowPlaying["currentTime"] as? Double
    {
      lastComplicationTransfer = (
        savedAt: Date(timeIntervalSince1970: savedAt),
        currentTime: currentTime,
        rate: context["playbackRate"] as? Float ?? 1
      )
    }
  }

  func syncHomeSections(sections: [Personalized.Section], enabledSections: [HomeSection]) {
    let excludedIDs: Set<String> = ["continue-listening", "continue-reading"]

    var bookCountByID: [String: Int] = [:]
    for section in sections {
      guard !excludedIDs.contains(section.id) else { continue }
      let count: Int
      switch section.entities {
      case .books(let books): count = books.count
      case .episodes(let podcasts), .podcasts(let podcasts): count = podcasts.count
      default: continue
      }
      guard count > 0 else { continue }
      bookCountByID[section.id] = count
    }

    var sectionMetadata: [[String: Any]] = []
    for sectionCase in enabledSections {
      guard let count = bookCountByID[sectionCase.rawValue] else { continue }
      sectionMetadata.append([
        "id": sectionCase.rawValue,
        "name": sectionCase.displayName,
        "count": count,
      ])
    }

    context["homeSections"] = sectionMetadata
    updateContext()
  }

  func sendPlaybackRate(_ rate: Float?) {
    let wasPlaying = isPhonePlaying

    if let rate {
      context["playbackRate"] = rate
      context["hasCurrentBook"] = true
    } else {
      context.removeValue(forKey: "playbackRate")
      context.removeValue(forKey: "hasCurrentBook")
      context.removeValue(forKey: "chapterProgress")
      context.removeValue(forKey: "currentBook")

      if var nowPlaying = context["nowPlaying"] as? [String: Any] {
        nowPlaying["isPlaying"] = false
        nowPlaying["savedAt"] = Date().timeIntervalSince1970
        context["nowPlaying"] = nowPlaying
      }
    }

    updateContext()

    if wasPlaying != isPhonePlaying {
      transferComplicationUpdate()
    }
  }

  func sendCurrentBook(
    id: String,
    title: String,
    author: String?,
    coverURL: URL?,
    duration: TimeInterval,
    chapterStarts: [Double] = [],
    chapterTitles: [String] = []
  ) {
    let remoteCoverURL =
      coverURL?.isFileURL == false
      ? coverURL : Audiobookshelf.shared.authentication.serverURL?.appendingPathComponent("api/items/\(id)/cover")

    var currentBook: [String: Any] = [
      "id": id,
      "title": title,
      "duration": duration,
      "chapterStarts": chapterStarts,
      "chapterTitles": chapterTitles,
    ]
    currentBook["author"] = author
    currentBook["coverURL"] = watchCompatibleCoverURL(from: remoteCoverURL)
    context["currentBook"] = currentBook
    updateContext()
    copyCurrentBook()
  }

  func copyCurrentBook() {
    guard let session, canDownloadToWatch else { return }

    guard UserPreferences.shared.keepCurrentBookOnWatch else {
      for transfer in session.outstandingFileTransfers {
        transfer.cancel()
      }
      copiedFiles = []
      return
    }

    guard let bookID = currentBookID,
      let book = try? LocalBook.fetch(bookID: bookID),
      book.mediaType.contains(.audiobook), book.isDownloaded
    else { return }

    let progress = try? MediaProgress.fetch(bookID: bookID)
    guard progress?.isFinished != true else { return }

    let transfers = session.outstandingFileTransfers
    let bookTransfers = transfers.filter { $0.file.metadata?["bookID"] as? String == bookID }
    for transfer in transfers where !bookTransfers.contains(transfer) {
      transfer.cancel()
    }

    copiedFiles.removeAll { !$0.hasPrefix("\(bookID)/") }

    guard !(watchDownloadedBookIDs + watchQueuedBookIDs).contains(bookID) else { return }

    let files = book.orderedTracks.compactMap { track in
      track.localPath.map { (track: track, url: $0, path: "\(bookID)/\(track.index).\($0.pathExtension)") }
    }
    guard files.count == book.tracks.count else { return }

    let sentFiles = copiedFiles + bookTransfers.compactMap { $0.file.metadata?["path"] as? String }
    let missingFiles = files.filter { !sentFiles.contains($0.path) }
    guard !missingFiles.isEmpty else { return }

    let coverURL = Audiobookshelf.shared.serverURL?.appendingPathComponent("api/items/\(bookID)/cover")
    let watchCoverURL = watchCompatibleCoverURL(from: coverURL) ?? ""
    let payload: [String: Any] = [
      "id": bookID,
      "title": book.title,
      "authorName": book.authorNames,
      "coverURL": watchCoverURL,
      "duration": book.duration,
      "chapters": watchChapters(book.orderedChapters.map { ($0.title, $0.start, $0.end) }),
      "tracks": files.map { file in
        [
          "index": file.track.index,
          "duration": file.track.duration,
          "size": file.track.size ?? 0,
          "ext": ".\(file.url.pathExtension)",
        ]
      },
      "currentTime": progress?.currentTime ?? 0,
    ]

    if sentFiles.isEmpty, let source = book.localCoverURL ?? coverURL {
      sendCover(from: source, watchCoverURL: watchCoverURL)
    }

    for file in missingFiles {
      session.transferFile(
        file.url,
        metadata: [
          "bookID": bookID,
          "path": file.path,
          "book": payload,
        ]
      )
    }

    updateContext()

    AppLogger.watchConnectivity.info("Copying \(bookID) to watch, \(missingFiles.count) of \(files.count) files")
  }

  private func sendCover(from source: URL, watchCoverURL: String) {
    let request = ImageRequest(url: source, processors: [ImageProcessors.Resize(width: 200, unit: .pixels)])
    Task {
      do {
        let image = try await ImagePipeline.shared.image(for: request)
        guard let data = image.jpegData(compressionQuality: 0.8) else { return }
        session?.transferUserInfo(["command": "cover", "url": watchCoverURL, "data": data])
      } catch {
        AppLogger.watchConnectivity.error("Failed to send cover to watch: \(error)")
      }
    }
  }

  private func handleFinishedCopy(of file: WCSessionFile, error: Error?) {
    guard let bookID = file.metadata?["bookID"] as? String,
      let path = file.metadata?["path"] as? String
    else { return }

    if let error {
      AppLogger.watchConnectivity.error("Failed to copy \(path): \(error)")

      if bookID == currentBookID, copyRetries < 3, (error as? WCError)?.code != .insufficientSpace {
        copyRetries += 1
        copyCurrentBook()
      }
    } else {
      copyRetries = 0
      copiedFiles.append(path)
    }

    updateContext()
  }

  func requestWatchDownload(bookID: String, podcastID: String? = nil) {
    watchEpisodePodcastIDs[bookID] = podcastID
    Task {
      await sendDownloadRequest(bookID: bookID, refreshOnly: false)
    }
  }

  func refreshQueuedWatchDownloads() {
    let queuedBookIDs = watchQueuedBookIDs
    guard !queuedBookIDs.isEmpty, canDownloadToWatch else { return }

    if let lastQueuedDownloadsRefresh, Date().timeIntervalSince(lastQueuedDownloadsRefresh) < 60 {
      return
    }
    lastQueuedDownloadsRefresh = Date()

    Task {
      for bookID in queuedBookIDs {
        await sendDownloadRequest(bookID: bookID, refreshOnly: true)
      }
    }
  }

  private func sendDownloadRequest(bookID: String, refreshOnly: Bool) async {
    guard let session, canDownloadToWatch else { return }

    let payload: [String: Any]
    do {
      payload = try await makeSessionPayload(
        bookID: bookID,
        podcastID: watchEpisodePodcastIDs[bookID],
        forDownload: true
      )
    } catch {
      AppLogger.watchConnectivity.error("Failed to prepare watch download for \(bookID): \(error)")
      return
    }

    for transfer in session.outstandingUserInfoTransfers
    where transfer.userInfo["command"] as? String == "downloadBook"
      && (transfer.userInfo["book"] as? [String: Any])?["id"] as? String == bookID
    {
      transfer.cancel()
    }

    let message: [String: Any] = [
      "command": "downloadBook",
      "book": payload,
      "sentAt": Date().timeIntervalSince1970,
      "refreshOnly": refreshOnly,
    ]

    session.transferUserInfo(message)

    if session.isReachable {
      session.sendMessage(message, replyHandler: nil) { error in
        AppLogger.watchConnectivity.error("Failed to send download request to watch: \(error)")
      }
    }

    AppLogger.watchConnectivity.info("Sent download request for \(bookID) to watch, refreshOnly=\(refreshOnly)")
  }

  private func updateWatchDownloadStatus(downloaded: [String], queued: [String]) {
    watchDownloadedBookIDs = downloaded
    watchQueuedBookIDs = queued

    for transfer in session?.outstandingFileTransfers ?? []
    where (downloaded + queued).contains(transfer.file.metadata?["bookID"] as? String ?? "") {
      transfer.cancel()
    }

    if let currentBookID, let book = try? LocalBook.fetch(bookID: currentBookID),
      copiedFiles.count == book.tracks.count
    {
      copiedFiles = []
    }
  }

  private func updateCanDownloadToWatch() {
    guard let session else { return }
    canDownloadToWatch = session.activationState == .activated && session.isPaired && session.isWatchAppInstalled
  }

  private func watchConnection() -> Data? {
    guard let server = Audiobookshelf.shared.authentication.server else { return nil }

    let token: Credentials
    switch server.token {
    case .bearer(let accessToken, _, let expiresAt, _):
      token = .bearer(accessToken: accessToken, refreshToken: "", expiresAt: expiresAt, legacyToken: nil)
    case .legacy, .apiKey:
      token = server.token
    }

    let connection = Connection(
      id: server.id,
      serverURL: server.baseURL,
      token: token,
      customHeaders: server.customHeaders,
      routes: server.routes
    )
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    return try? encoder.encode(connection)
  }

  private func watchBookItem(_ book: Book) -> [String: Any] {
    var item: [String: Any] = [
      "id": book.id,
      "title": book.title,
      "duration": book.duration,
    ]
    item["author"] = book.authorName
    item["coverURL"] = watchCompatibleCoverURL(from: book.coverURL())
    return item
  }

  private func watchEpisodeItems(_ podcasts: [Podcast]) -> [[String: Any]] {
    podcasts.compactMap { podcast in
      guard let episode = podcast.recentEpisode else { return nil }
      var item: [String: Any] = [
        "id": episode.id,
        "podcastID": podcast.id,
        "title": episode.title,
        "author": podcast.title,
        "duration": episode.duration ?? 0,
      ]
      item["coverURL"] = watchCompatibleCoverURL(from: podcast.coverURL())
      return item
    }
  }

  private func watchPodcastItem(_ podcast: Podcast) -> [String: Any] {
    var item: [String: Any] = [
      "id": podcast.id,
      "title": podcast.title,
    ]
    item["author"] = podcast.author
    item["coverURL"] = watchCompatibleCoverURL(from: podcast.coverURL())
    return item
  }

  private func watchCompatibleCoverURL(from url: URL?) -> String? {
    guard let url = url else { return nil }

    var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
    components?.queryItems = [
      URLQueryItem(name: "width", value: "200"),
      URLQueryItem(name: "format", value: "jpeg"),
    ]
    return components?.url?.absoluteString ?? url.absoluteString
  }
}

extension WatchConnectivityManager: WCSessionDelegate {
  func session(
    _ session: WCSession,
    activationDidCompleteWith activationState: WCSessionActivationState,
    error: Error?
  ) {
    if let error {
      AppLogger.watchConnectivity.error(
        "Watch session activation failed: \(error)"
      )
    } else {
      AppLogger.watchConnectivity.info(
        "Watch session activated with state: \(activationState.rawValue)"
      )

      Task { @MainActor in
        updateCanDownloadToWatch()
        refreshQueuedWatchDownloads()
        copyCurrentBook()
      }

      Task {
        if activationState == .activated, Audiobookshelf.shared.authentication.server != nil {
          try? await Task.sleep(nanoseconds: 1_000_000_000)
          syncCachedDataToWatch()
        }
      }
    }
  }

  private func syncCachedDataToWatch() {
    guard let personalized = Audiobookshelf.shared.libraries.getCachedPersonalized() else {
      AppLogger.watchConnectivity.info("No cached personalized data to sync to watch")
      return
    }

    for section in personalized.sections {
      if section.id == "continue-listening" {
        syncContinueListening(section.entities)
        AppLogger.watchConnectivity.info(
          "Synced cached continue listening to watch on activation"
        )
        break
      }
    }

    syncHomeSections(
      sections: personalized.sections,
      enabledSections: UserPreferences.shared.homeSections
    )
  }

  func sessionWatchStateDidChange(_ session: WCSession) {
    Task { @MainActor in
      updateCanDownloadToWatch()
    }
  }

  func sessionDidBecomeInactive(_ session: WCSession) {
    AppLogger.watchConnectivity.info("Watch session became inactive")
  }

  func sessionDidDeactivate(_ session: WCSession) {
    AppLogger.watchConnectivity.info("Watch session deactivated, reactivating...")
    session.activate()
  }

  func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
    let file = fileTransfer.file
    Task { @MainActor in
      handleFinishedCopy(of: file, error: error)
    }
  }

  func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
    AppLogger.watchConnectivity.debug("Received message from watch: \(message)")

    guard let command = message["command"] as? String else { return }

    Task { @MainActor in
      switch command {
      case "play":
        if let bookID = message["bookID"] as? String {
          handlePlayCommand(
            bookID: bookID,
            podcastID: message["podcastID"] as? String,
            currentTime: message["currentTime"] as? Double
          )
        }
      case "changePlaybackRate":
        if let rate = message["rate"] as? Float {
          PlayerManager.shared.current?.speed.onValueChanged(Double(rate))
        }
      case "reportProgress":
        if let bookID = message["bookID"] as? String,
          let sessionID = message["sessionID"] as? String,
          let currentTime = message["currentTime"] as? Double,
          let timeListened = message["timeListened"] as? Double,
          let duration = message["duration"] as? Double
        {
          handleProgressReport(
            bookID: bookID,
            sessionID: sessionID,
            currentTime: currentTime,
            timeListened: timeListened,
            duration: duration
          )
        }
      default:
        AppLogger.watchConnectivity.warning(
          "Unknown command from watch: \(command)"
        )
      }
    }
  }

  func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
    switch userInfo["command"] as? String {
    case "syncLocalSessions":
      guard let sessionsData = userInfo["sessions"] as? [[String: Any]] else { return }

      AppLogger.watchConnectivity.info("Received \(sessionsData.count) local sessions from watch")

      Task {
        _ = await receiveLocalSessions(sessionsData)
      }

    case "syncDownloadedBooks":
      let bookIDs = userInfo["bookIDs"] as? [String] ?? []
      let queuedBookIDs = userInfo["queuedBookIDs"] as? [String] ?? []

      AppLogger.watchConnectivity.info(
        "Received \(bookIDs.count) downloaded and \(queuedBookIDs.count) queued book IDs from watch"
      )

      Task { @MainActor in
        updateWatchDownloadStatus(downloaded: bookIDs, queued: queuedBookIDs)
        refreshProgress()
      }

    case "addBookmark":
      guard let bookID = userInfo["bookID"] as? String,
        let title = userInfo["title"] as? String,
        let time = userInfo["time"] as? Int
      else { return }

      let isRename = userInfo["rename"] as? Bool ?? false

      Task {
        do {
          if let bookmark = try Bookmark.fetch(bookID: bookID, time: time) {
            guard isRename else { return }
            try await BookmarkSyncQueue.shared.update(bookmark: bookmark, newTitle: title)
          } else {
            _ = try await BookmarkSyncQueue.shared.create(bookID: bookID, title: title, time: time)
          }
        } catch {
          AppLogger.watchConnectivity.error("Failed to save watch bookmark: \(error)")
        }
      }

    default:
      break
    }
  }

  func session(
    _ session: WCSession,
    didReceiveMessage message: [String: Any],
    replyHandler: @escaping ([String: Any]) -> Void
  ) {
    AppLogger.watchConnectivity.debug("Received message with reply from watch: \(message)")

    guard let command = message["command"] as? String else {
      replyHandler(["error": "Missing command"])
      return
    }

    Task {
      switch command {
      case "startSession":
        guard let bookID = message["bookID"] as? String else {
          replyHandler(["error": "Missing bookID"])
          return
        }

        let forDownload = message["forDownload"] as? Bool ?? false
        await handleStartSession(
          bookID: bookID,
          podcastID: message["podcastID"] as? String,
          forDownload: forDownload,
          replyHandler: replyHandler
        )

      case "fetchSectionBooks":
        guard let sectionID = message["sectionID"] as? String else {
          replyHandler(["error": "Missing sectionID"])
          return
        }
        await handleFetchSectionBooks(sectionID: sectionID, replyHandler: replyHandler)

      case "syncLocalSessions":
        guard let sessionsData = message["sessions"] as? [[String: Any]] else {
          replyHandler(["error": "Missing sessions"])
          return
        }
        if await receiveLocalSessions(sessionsData) {
          replyHandler(["success": true])
        } else {
          replyHandler(["error": "Failed to sync local sessions"])
        }

      case "sleepTimer":
        handleSleepTimer(message, replyHandler: replyHandler)

      case "fetchBookmarks":
        guard let bookID = message["bookID"] as? String else {
          replyHandler(["error": "Missing bookID"])
          return
        }
        handleFetchBookmarks(bookID: bookID, replyHandler: replyHandler)

      case "refreshContinueListening":
        refreshContinueListening()
        replyHandler([:])

      default:
        replyHandler(["error": "Unknown command: \(command)"])
      }
    }
  }

  private func handleSleepTimer(
    _ message: [String: Any],
    replyHandler: @escaping ([String: Any]) -> Void
  ) {
    guard let timer = PlayerManager.shared.current?.timer as? TimerPickerSheetViewModel, !timer.current.isAlarm else {
      replyHandler(["error": "Sleep timer unavailable"])
      return
    }

    switch message["action"] as? String {
    case "preset":
      if let minutes = message["value"] as? Int {
        timer.completedAlert = nil
        timer.onQuickTimerSelected(minutes)
      }
    case "chapter":
      if let count = message["value"] as? Int {
        timer.completedAlert = nil
        timer.onChaptersChanged(count)
        timer.onStartTimerTapped()
      }
    case "cancel":
      timer.onOffSelected()
    default:
      break
    }

    var reply: [String: Any] = [
      "chapterEstimates": (1...max(1, timer.maxRemainingChapters)).compactMap {
        timer.calculateChapterDuration(for: $0)
      }
    ]
    switch timer.current {
    case .preset(let remaining), .custom(let remaining):
      reply["remaining"] = remaining
    case .chapters(let count):
      reply["remaining"] = timer.calculateChapterDuration(for: count)
    case .atTime, .duration, .none:
      break
    }
    replyHandler(reply)
  }

  private func handleFetchBookmarks(
    bookID: String,
    replyHandler: @escaping ([String: Any]) -> Void
  ) {
    do {
      let bookmarks = try Bookmark.fetch(bookID: bookID)
      replyHandler(["bookmarks": bookmarks.map { ["time": $0.time, "title": $0.title] as [String: Any] }])
    } catch {
      AppLogger.watchConnectivity.error("Failed to fetch bookmarks for watch: \(error)")
      replyHandler(["error": error.localizedDescription])
    }
  }

  private func handleStartSession(
    bookID: String,
    podcastID: String?,
    forDownload: Bool,
    replyHandler: @escaping ([String: Any]) -> Void
  ) async {
    if forDownload, let podcastID {
      watchEpisodePodcastIDs[bookID] = podcastID
    }

    do {
      replyHandler(try await makeSessionPayload(bookID: bookID, podcastID: podcastID, forDownload: forDownload))
    } catch {
      AppLogger.watchConnectivity.error("Failed to start session: \(error)")
      replyHandler(["error": error.localizedDescription])
    }
  }

  private func makeSessionPayload(
    bookID: String,
    podcastID: String?,
    forDownload: Bool
  ) async throws -> [String: Any] {
    guard let serverURL = Audiobookshelf.shared.authentication.serverURL else {
      throw NSError(
        domain: "WatchConnectivity",
        code: -1,
        userInfo: [NSLocalizedDescriptionKey: "No server URL"]
      )
    }

    let itemID = podcastID ?? bookID
    let libraryItem: PlaySession.LibraryItem
    let sessionID: String?
    let sessionTracks: [AudioTrack]?
    let sessionCurrentTime: Double?

    if forDownload {
      if let podcastID {
        libraryItem = .podcast(try await Audiobookshelf.shared.podcasts.fetch(id: podcastID))
      } else {
        libraryItem = .book(try await Audiobookshelf.shared.books.fetch(id: bookID))
      }
      sessionID = nil
      sessionTracks = nil
      sessionCurrentTime = nil
    } else {
      let playSession = try await Audiobookshelf.shared.sessions.start(
        itemID: itemID,
        episodeID: podcastID == nil ? nil : bookID,
        forceTranscode: true,
        sessionType: .watch,
        timeout: 30
      )
      libraryItem = playSession.libraryItem
      sessionID = playSession.id
      sessionTracks = playSession.audioTracks
      sessionCurrentTime = playSession.currentTime
    }

    var payload: [String: Any]
    let itemTracks: [AudioTrack]

    switch libraryItem {
    case .book(let book):
      itemTracks = book.tracks ?? []
      payload = [
        "title": book.title,
        "authorName": book.authorName ?? "",
        "coverURL": watchCompatibleCoverURL(from: book.coverURL()) ?? "",
        "duration": book.duration,
        "chapters": watchChapters(book.chapters?.map { ($0.title, $0.start, $0.end) }),
      ]
    case .podcast(let podcast):
      guard let episode = podcast.media.episodes?.first(where: { $0.id == bookID }) else {
        throw NSError(
          domain: "WatchConnectivity",
          code: -1,
          userInfo: [NSLocalizedDescriptionKey: "Episode not found"]
        )
      }
      itemTracks = episode.audioTrack.map { [$0] } ?? []
      payload = [
        "podcastID": podcast.id,
        "title": episode.title,
        "authorName": podcast.title,
        "coverURL": watchCompatibleCoverURL(from: podcast.coverURL()) ?? "",
        "duration": episode.duration ?? 0,
        "chapters": watchChapters(episode.chapters?.map { ($0.title, $0.start, $0.end) }),
      ]
    }

    guard let token = Audiobookshelf.shared.authentication.server?.token else {
      throw NSError(
        domain: "WatchConnectivity",
        code: -1,
        userInfo: [NSLocalizedDescriptionKey: "No server URL or token"]
      )
    }

    let tracks: [[String: Any]] = (sessionTracks ?? itemTracks).map { audioTrack in
      let trackURL: String
      if forDownload, let ino = audioTrack.ino {
        var url = serverURL.appendingPathComponent("api/items/\(itemID)/file/\(ino)/download")
        switch token {
        case .legacy(let tokenValue):
          url.append(queryItems: [URLQueryItem(name: "token", value: tokenValue)])
        case .bearer(let accessToken, _, _, _):
          url.append(queryItems: [URLQueryItem(name: "token", value: accessToken)])
        case .apiKey(let key):
          url.append(queryItems: [URLQueryItem(name: "token", value: key)])
        }
        trackURL = url.absoluteString
      } else if let sessionID = sessionID {
        let baseURLString = serverURL.absoluteString.trimmingCharacters(
          in: CharacterSet(charactersIn: "/")
        )
        trackURL =
          "\(baseURLString)/public/session/\(sessionID)/track/\(audioTrack.index)"
      } else {
        trackURL = ""
      }

      return [
        "index": audioTrack.index,
        "duration": audioTrack.duration,
        "size": audioTrack.metadata?.size ?? 0,
        "ext": audioTrack.metadata?.ext ?? "",
        "url": trackURL,
      ]
    }

    if let sessionID = sessionID {
      AppLogger.watchConnectivity.info(
        "Created session \(sessionID) for book \(bookID), forDownload=\(forDownload)"
      )
    } else {
      AppLogger.watchConnectivity.info(
        "Fetched book \(bookID) for download, forDownload=\(forDownload)"
      )
    }

    payload["id"] = bookID
    payload["sessionID"] = sessionID ?? ""
    payload["currentTime"] = sessionCurrentTime
    payload["tracks"] = tracks
    return payload
  }

  private func watchChapters(_ chapters: [(title: String, start: Double, end: Double)]?) -> [[String: Any]] {
    (chapters ?? []).enumerated().map { index, chapter in
      [
        "id": index,
        "title": chapter.title,
        "start": chapter.start,
        "end": chapter.end,
      ]
    }
  }

  private func handleFetchSectionBooks(
    sectionID: String,
    replyHandler: @escaping ([String: Any]) -> Void
  ) async {
    do {
      let personalized: Personalized
      if let cached = Audiobookshelf.shared.libraries.getCachedPersonalized() {
        personalized = cached
      } else {
        personalized = try await Audiobookshelf.shared.libraries.fetchPersonalized()
      }

      switch personalized.sections.first(where: { $0.id == sectionID })?.entities {
      case .books(let books):
        replyHandler(["books": books.map(watchBookItem)])
      case .episodes(let podcasts):
        replyHandler(["books": watchEpisodeItems(podcasts)])
      case .podcasts(let podcasts):
        replyHandler(["podcasts": podcasts.map(watchPodcastItem)])
      default:
        replyHandler(["error": "Section not found"])
      }
    } catch {
      AppLogger.watchConnectivity.error("Failed to fetch section books: \(error)")
      replyHandler(["error": error.localizedDescription])
    }
  }

  private func receiveLocalSessions(_ sessionsData: [[String: Any]]) async -> Bool {
    let sessionIDs = Set(sessionsData.compactMap { $0["id"] as? String })
    syncedLocalSessions = syncedLocalSessions.filter { sessionIDs.contains($0.key) }

    for dict in sessionsData {
      guard let id = dict["id"] as? String,
        let bookID = dict["bookID"] as? String,
        let duration = dict["duration"] as? Double,
        let currentTime = dict["currentTime"] as? Double,
        let updatedAt = dict["updatedAt"] as? Double,
        updatedAt > syncedLocalSessions[id, default: 0],
        updatedAt > (pendingLocalSessions[id]?["updatedAt"] as? Double ?? 0)
      else { continue }

      let watchUpdatedAt = Date(timeIntervalSince1970: updatedAt)
      let existingUpdatedAt = (try? MediaProgress.fetch(bookID: bookID))?.lastUpdate ?? .distantPast
      if watchUpdatedAt > existingUpdatedAt {
        let safeDuration = max(duration, 1)
        try? MediaProgress.updateProgress(
          for: bookID,
          currentTime: currentTime,
          duration: safeDuration,
          progress: min(1, max(0, currentTime / safeDuration)),
          lastUpdate: watchUpdatedAt
        )
      }

      pendingLocalSessions[id] = dict
    }

    if localSessionSyncTask == nil, !pendingLocalSessions.isEmpty {
      localSessionSyncTask = Task { await drainLocalSessions() }
    }

    return await localSessionSyncTask?.value ?? true
  }

  private func drainLocalSessions() async -> Bool {
    var attempts = 0
    while session?.hasContentPending == true, attempts < 10 {
      try? await Task.sleep(for: .seconds(1))
      attempts += 1
    }

    var succeeded = true
    while !pendingLocalSessions.isEmpty {
      let sessionsData = pendingLocalSessions.values.filter { dict in
        guard let id = dict["id"] as? String, let updatedAt = dict["updatedAt"] as? Double else { return false }
        return updatedAt > syncedLocalSessions[id, default: 0]
      }
      pendingLocalSessions.removeAll()

      let posted = await postLocalSessions(sessionsData)
      if !posted {
        succeeded = false
      }
    }

    localSessionSyncTask = nil
    context["syncedLocalSessions"] = syncedLocalSessions
    refreshProgress()
    return succeeded
  }

  private func postLocalSessions(_ sessionsData: [[String: Any]]) async -> Bool {
    var sessionSyncs: [SessionSync] = []
    var syncedUpdatedAt: [String: Double] = [:]

    for dict in sessionsData {
      guard let id = dict["id"] as? String,
        let bookID = dict["bookID"] as? String,
        let duration = dict["duration"] as? Double,
        let startTime = dict["startTime"] as? Double,
        let currentTime = dict["currentTime"] as? Double,
        let timeListening = dict["timeListening"] as? Double,
        let startedAt = dict["startedAt"] as? Double,
        let updatedAt = dict["updatedAt"] as? Double
      else { continue }

      let podcastID = dict["podcastID"] as? String

      sessionSyncs.append(
        SessionSync(
          id: id,
          libraryItemId: podcastID ?? bookID,
          episodeId: podcastID == nil ? nil : bookID,
          mediaType: podcastID == nil ? "book" : "podcast",
          duration: duration,
          startTime: startTime,
          currentTime: currentTime,
          timeListening: timeListening,
          startedAt: Int(startedAt * 1000),
          updatedAt: Int(updatedAt * 1000),
          deviceInfo: SessionSync.DeviceInfo(
            deviceID: Self.watchDeviceID,
            clientName: "AudioBooth Watch",
            model: nil
          )
        )
      )
      syncedUpdatedAt[id] = updatedAt
    }

    guard !sessionSyncs.isEmpty else { return true }

    do {
      try await Audiobookshelf.shared.sessions.syncLocalSessions(sessionSyncs)
      syncedLocalSessions.merge(syncedUpdatedAt) { max($0, $1) }
      AppLogger.watchConnectivity.info("Synced \(sessionSyncs.count) watch local sessions")
      return true
    } catch {
      AppLogger.watchConnectivity.error("Failed to sync watch local sessions: \(error)")
      return false
    }
  }

  private func handleProgressReport(
    bookID: String,
    sessionID: String,
    currentTime: Double,
    timeListened: Double,
    duration: Double
  ) {
    Task {
      do {
        let safeDuration = max(duration, 1)
        try? MediaProgress.updateProgress(
          for: bookID,
          currentTime: currentTime,
          duration: safeDuration,
          progress: min(1, max(0, currentTime / safeDuration))
        )

        try await Audiobookshelf.shared.sessions.sync(
          sessionID,
          timeListened: timeListened,
          currentTime: currentTime
        )

        AppLogger.watchConnectivity.debug("Synced watch progress: \(currentTime)s")
      } catch {
        AppLogger.watchConnectivity.error("Failed to sync watch progress: \(error)")
      }
    }
  }

  private func handlePlayCommand(bookID: String, podcastID: String?, currentTime: Double? = nil) {
    Task { @MainActor in
      do {
        if let podcastID {
          await PlayerManager.shared.open(episodeID: bookID, podcastID: podcastID)
        } else if let book = try LocalBook.fetch(bookID: bookID) {
          PlayerManager.shared.setCurrent(book)
        } else {
          AppLogger.watchConnectivity.info("Book not found locally, fetching from server...")
          let session = try await Audiobookshelf.shared.sessions.start(
            itemID: bookID,
            forceTranscode: false,
            timeout: 30
          )

          if case .book(let book) = session.libraryItem {
            PlayerManager.shared.setCurrent(book)
          }
        }

        guard let current = PlayerManager.shared.current, current.id == bookID else { return }

        if let currentTime, let player = current as? BookPlayerModel {
          player.seekToTime(currentTime)
        }
        current.onPlayTapped()
        PlayerManager.shared.showFullPlayer()
      } catch {
        AppLogger.watchConnectivity.error(
          "Failed to handle play command: \(error)"
        )
      }
    }
  }
}
