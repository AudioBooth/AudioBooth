import API
import Combine
import Foundation
import Nuke
import OSLog
import WatchConnectivity
import WatchKit
import WidgetKit

struct DownloadStatus: Equatable {
  let downloaded: [String]
  let queued: [String]

  static var current: DownloadStatus {
    let books = LocalBookStorage.shared.books
    return DownloadStatus(
      downloaded: books.filter { $0.isDownloaded }.map { $0.id },
      queued: books.filter { !$0.isDownloaded }.map { $0.id }
    )
  }
}

struct WatchHomeSection: Identifiable, Hashable {
  let id: String
  let name: String
  let count: Int
}

struct PhonePlayback {
  let bookID: String
  let currentTime: Double
  let isPlaying: Bool
  let savedAt: Date

  init?(dictionary: [String: Any]) {
    guard let bookID = dictionary["bookID"] as? String,
      let currentTime = dictionary["currentTime"] as? Double,
      let isPlaying = dictionary["isPlaying"] as? Bool,
      let savedAt = dictionary["savedAt"] as? Double
    else { return nil }

    self.bookID = bookID
    self.currentTime = currentTime
    self.isPlaying = isPlaying
    self.savedAt = Date(timeIntervalSince1970: savedAt)
  }
}

struct PhoneSleepTimer {
  let selection: TimerPickerSheet.Selection
  let chapterEstimates: [TimeInterval]

  init?(dictionary: [String: Any]) {
    guard dictionary["error"] == nil else { return nil }

    if let remaining = dictionary["remaining"] as? Double {
      selection = .endsAt(Date().addingTimeInterval(remaining))
    } else {
      selection = .none
    }

    chapterEstimates = dictionary["chapterEstimates"] as? [Double] ?? []
  }
}

final class WatchConnectivityManager: NSObject, ObservableObject {
  static let shared = WatchConnectivityManager()

  @Published var continueListeningBooks: [WatchBook] = []
  @Published var progress: [String: Double] = [:]
  private(set) var progressUpdatedAt: [String: Double] = [:]
  @Published var hasCurrentBook: Bool = false
  @Published var playbackRate: Float = 1.0
  @Published var homeSections: [WatchHomeSection] = []
  private var chapterProgress: Double?
  private(set) var currentBook: WatchBook?
  @Published private(set) var copyingBook: WatchBook?
  private var currentBookChapterStarts: [Double] = []
  private var currentBookChapterTitles: [String] = []
  private var loadingCoverBookID: String?
  private var phonePlayback: PhonePlayback?
  private let phonePlaybackMaxAge: TimeInterval = 3600
  private var connectionData: Data?

  var customHeaders: [String: String] {
    Audiobookshelf.shared.authentication.server?.customHeaders ?? [:]
  }

  var skipForwardInterval: Double {
    get {
      let value = UserDefaults.standard.double(forKey: Keys.skipForwardInterval)
      return value > 0 ? value : 30
    }
    set {
      UserDefaults.standard.set(newValue, forKey: Keys.skipForwardInterval)
    }
  }

  var skipBackwardInterval: Double {
    get {
      let value = UserDefaults.standard.double(forKey: Keys.skipBackwardInterval)
      return value > 0 ? value : 30
    }
    set {
      UserDefaults.standard.set(newValue, forKey: Keys.skipBackwardInterval)
    }
  }

  private var session: WCSession?
  private var cancellables = Set<AnyCancellable>()
  private var backgroundTasks: [WKWatchConnectivityRefreshBackgroundTask] = []
  private var pendingDownloadRequests = 0
  private var sessionObservations: [NSKeyValueObservation] = []

  private enum Keys {
    static let continueListeningBooks = "continue_listening_books"
    static let progress = "progress"
    static let progressUpdatedAt = "progress_updated_at"
    static let skipForwardInterval = "skip_forward_interval"
    static let skipBackwardInterval = "skip_backward_interval"
  }

  var isReachable: Bool {
    session?.isReachable ?? false
  }

  private override init() {
    super.init()

    loadPersistedState()
    setupObservers()

    if WCSession.isSupported() {
      session = WCSession.default
      session?.delegate = self
      observeSessionState()
      session?.activate()
    }
  }

  private func setupObservers() {
    LocalBookStorage.shared.$books
      .dropFirst()
      .map { books in
        DownloadStatus(
          downloaded: books.filter { $0.isDownloaded }.map { $0.id },
          queued: books.filter { !$0.isDownloaded }.map { $0.id }
        )
      }
      .removeDuplicates()
      .receive(on: DispatchQueue.main)
      .sink { [weak self] status in
        self?.sendDownloadStatus(status)
      }
      .store(in: &cancellables)
  }

  private func loadPersistedState() {
    if let data = UserDefaults.standard.data(forKey: Keys.continueListeningBooks),
      let books = try? JSONDecoder().decode([WatchBook].self, from: data)
    {
      continueListeningBooks = books
      AppLogger.watchConnectivity.info("Loaded \(books.count) persisted books")
    }

    if let progressData = UserDefaults.standard.dictionary(forKey: Keys.progress)
      as? [String: Double]
    {
      progress = progressData
    }

    if let updatedAtData = UserDefaults.standard.dictionary(forKey: Keys.progressUpdatedAt)
      as? [String: Double]
    {
      progressUpdatedAt = updatedAtData
    }
  }

  private func persistBooks(_ books: [WatchBook]) {
    guard let data = try? JSONEncoder().encode(books) else { return }
    UserDefaults.standard.set(data, forKey: Keys.continueListeningBooks)
    persistProgress()
  }

  private func persistProgress() {
    UserDefaults.standard.set(progress, forKey: Keys.progress)
    UserDefaults.standard.set(progressUpdatedAt, forKey: Keys.progressUpdatedAt)
  }

  func recordLocalProgress(bookID: String, currentTime: Double) {
    progress[bookID] = currentTime
    progressUpdatedAt[bookID] = Date().timeIntervalSince1970
    persistProgress()
    LocalBookStorage.shared.updateProgress(for: bookID, currentTime: currentTime)
  }

  func changePlaybackRate(_ rate: Float) {
    guard let session = session, session.isReachable else {
      AppLogger.watchConnectivity.warning("Cannot change playback rate - session not reachable")
      return
    }

    let message: [String: Any] = [
      "command": "changePlaybackRate",
      "rate": rate,
    ]
    session.sendMessage(message, replyHandler: nil) { error in
      AppLogger.watchConnectivity.error("Failed to send playback rate command to iOS: \(error)")
    }
  }

  func sendSleepTimerCommand(action: String, value: Int? = nil) async -> PhoneSleepTimer? {
    guard let session, session.isReachable else {
      AppLogger.watchConnectivity.warning("Cannot send sleep timer command - session not reachable")
      return nil
    }

    var message: [String: Any] = [
      "command": "sleepTimer",
      "action": action,
    ]
    message["value"] = value

    return await withCheckedContinuation { continuation in
      session.sendMessage(
        message,
        replyHandler: { response in
          continuation.resume(returning: PhoneSleepTimer(dictionary: response))
        },
        errorHandler: { error in
          AppLogger.watchConnectivity.error("Failed to send sleep timer command: \(error)")
          continuation.resume(returning: nil)
        }
      )
    }
  }

  func sendBookmark(bookID: String, title: String, time: Int, isRename: Bool = false) {
    guard let session, session.activationState == .activated else {
      AppLogger.watchConnectivity.warning("Cannot send bookmark - session not activated")
      return
    }

    for transfer in bookmarkTransfers(bookID: bookID) where transfer.userInfo["time"] as? Int == time {
      transfer.cancel()
    }

    session.transferUserInfo([
      "command": "addBookmark",
      "bookID": bookID,
      "title": title,
      "time": time,
      "rename": isRename,
    ])
  }

  func bookmarkTimesInFlight(bookID: String) -> Set<Int> {
    Set(bookmarkTransfers(bookID: bookID).compactMap { $0.userInfo["time"] as? Int })
  }

  private func bookmarkTransfers(bookID: String) -> [WCSessionUserInfoTransfer] {
    session?.outstandingUserInfoTransfers.filter {
      $0.userInfo["command"] as? String == "addBookmark" && $0.userInfo["bookID"] as? String == bookID
    } ?? []
  }

  func fetchBookmarks(bookID: String) async -> [WatchBookmark]? {
    guard let session, session.isReachable else {
      AppLogger.watchConnectivity.warning("Cannot fetch bookmarks - session not reachable")
      return nil
    }

    return await withCheckedContinuation { continuation in
      let message: [String: Any] = [
        "command": "fetchBookmarks",
        "bookID": bookID,
      ]
      session.sendMessage(
        message,
        replyHandler: { response in
          let bookmarks = (response["bookmarks"] as? [[String: Any]])?.compactMap { WatchBookmark(dictionary: $0) }
          continuation.resume(returning: bookmarks)
        },
        errorHandler: { error in
          AppLogger.watchConnectivity.error("Failed to fetch bookmarks: \(error)")
          continuation.resume(returning: nil)
        }
      )
    }
  }

  func playOnPhone(_ book: WatchBook, currentTime: Double) {
    guard let session, session.isReachable else {
      AppLogger.watchConnectivity.warning("Cannot play on iPhone - session not reachable")
      return
    }

    var message: [String: Any] = [
      "command": "play",
      "bookID": book.id,
      "currentTime": currentTime,
    ]
    message["podcastID"] = book.podcastID
    session.sendMessage(message, replyHandler: nil) { error in
      AppLogger.watchConnectivity.error("Failed to send play command to iOS: \(error)")
    }
  }

  func refreshContinueListening() async {
    guard let session = session, session.isReachable else {
      AppLogger.watchConnectivity.warning("Cannot refresh - session not reachable")
      return
    }

    await withCheckedContinuation { continuation in
      let message: [String: Any] = ["command": "refreshContinueListening"]
      session.sendMessage(
        message,
        replyHandler: { _ in
          continuation.resume()
        }
      ) { error in
        AppLogger.watchConnectivity.error("Failed to refresh continue listening: \(error)")
        continuation.resume()
      }
    }
  }

  func fetchSection(sectionID: String) async -> (books: [WatchBook], podcasts: [WatchPodcast])? {
    guard let session = session, session.isReachable else {
      AppLogger.watchConnectivity.warning("Cannot fetch section - session not reachable")
      return nil
    }

    return await withCheckedContinuation { continuation in
      let message: [String: Any] = [
        "command": "fetchSectionBooks",
        "sectionID": sectionID,
      ]
      session.sendMessage(
        message,
        replyHandler: { response in
          if let error = response["error"] as? String {
            AppLogger.watchConnectivity.error("Failed to fetch section books: \(error)")
            continuation.resume(returning: nil)
            return
          }
          let booksData = response["books"] as? [[String: Any]]
          let podcastsData = response["podcasts"] as? [[String: Any]]
          guard booksData != nil || podcastsData != nil else {
            continuation.resume(returning: nil)
            return
          }
          let books = booksData?.compactMap { WatchBook(dictionary: $0) } ?? []
          let podcasts = podcastsData?.compactMap { WatchPodcast(dictionary: $0) } ?? []
          continuation.resume(returning: (books, podcasts))
        },
        errorHandler: { error in
          AppLogger.watchConnectivity.error("fetchSectionBooks error: \(error)")
          continuation.resume(returning: nil)
        }
      )
    }
  }

  func sendDownloadStatus(_ status: DownloadStatus = .current) {
    guard let session, session.activationState == .activated else { return }

    for transfer in session.outstandingUserInfoTransfers
    where transfer.userInfo["command"] as? String == "syncDownloadedBooks" {
      transfer.cancel()
    }

    session.transferUserInfo([
      "command": "syncDownloadedBooks",
      "bookIDs": status.downloaded,
      "queuedBookIDs": status.queued,
    ])

    AppLogger.watchConnectivity.info(
      "Sent \(status.downloaded.count) downloaded and \(status.queued.count) queued book IDs to iPhone"
    )
  }

  func handleBackgroundTask(_ task: WKWatchConnectivityRefreshBackgroundTask) {
    backgroundTasks.append(task)
    completeBackgroundTasksIfNeeded()

    Task { [weak self] in
      try? await Task.sleep(for: .seconds(10))
      guard let self, let index = backgroundTasks.firstIndex(where: { $0 === task }) else { return }
      backgroundTasks.remove(at: index)
      task.setTaskCompletedWithSnapshot(false)
    }
  }

  private func observeSessionState() {
    guard let session else { return }

    let onChange: () -> Void = { [weak self] in
      Task { @MainActor in
        self?.completeBackgroundTasksIfNeeded()
      }
    }

    sessionObservations = [
      session.observe(\.hasContentPending) { _, _ in onChange() },
      session.observe(\.activationState) { _, _ in onChange() },
    ]
  }

  private func completeBackgroundTasksIfNeeded() {
    guard !backgroundTasks.isEmpty,
      let session,
      session.activationState == .activated,
      !session.hasContentPending,
      pendingDownloadRequests == 0
    else { return }

    for task in backgroundTasks {
      task.setTaskCompletedWithSnapshot(false)
    }
    backgroundTasks.removeAll()
  }

  func reportProgress(
    bookID: String,
    podcastID: String?,
    sessionID: String?,
    currentTime: Double,
    timeListened: Double,
    duration: Double
  ) {
    recordLocalProgress(bookID: bookID, currentTime: currentTime)

    guard let session, session.isReachable, let sessionID, !sessionID.isEmpty else {
      recordLocalSession(
        bookID: bookID,
        podcastID: podcastID,
        currentTime: currentTime,
        timeListened: timeListened,
        duration: duration
      )
      return
    }

    let message: [String: Any] = [
      "command": "reportProgress",
      "bookID": bookID,
      "sessionID": sessionID,
      "currentTime": currentTime,
      "timeListened": timeListened,
      "duration": duration,
    ]

    session.sendMessage(message, replyHandler: nil) { _ in
      Task { @MainActor in
        self.recordLocalSession(
          bookID: bookID,
          podcastID: podcastID,
          currentTime: currentTime,
          timeListened: timeListened,
          duration: duration
        )
      }
    }
  }

  private func recordLocalSession(
    bookID: String,
    podcastID: String?,
    currentTime: Double,
    timeListened: Double,
    duration: Double
  ) {
    if let session, session.activationState == .activated {
      pruneSyncedLocalSessions(session.receivedApplicationContext)
    }

    WatchLocalSessionStore.shared.record(
      bookID: bookID,
      podcastID: podcastID,
      currentTime: currentTime,
      timeListened: timeListened,
      duration: duration
    )

    flushLocalSessions()
  }

  func flushLocalSessions() {
    guard let session, session.activationState == .activated else { return }

    let localSessions = WatchLocalSessionStore.shared.sessions
    guard !localSessions.isEmpty else { return }

    let payload: [[String: Any]] = localSessions.map { localSession in
      var dict: [String: Any] = [
        "id": localSession.id,
        "bookID": localSession.bookID,
        "duration": localSession.duration,
        "startTime": localSession.startTime,
        "currentTime": localSession.currentTime,
        "timeListening": localSession.timeListening,
        "startedAt": localSession.startedAt.timeIntervalSince1970,
        "updatedAt": localSession.updatedAt.timeIntervalSince1970,
      ]
      dict["podcastID"] = localSession.podcastID
      return dict
    }

    let message: [String: Any] = [
      "command": "syncLocalSessions",
      "sessions": payload,
    ]

    AppLogger.watchConnectivity.info("Flushing \(localSessions.count) local sessions to iPhone")

    for transfer in session.outstandingUserInfoTransfers
    where transfer.userInfo["command"] as? String == "syncLocalSessions" {
      transfer.cancel()
    }
    session.transferUserInfo(message)

    guard session.isReachable else { return }

    session.sendMessage(
      message,
      replyHandler: { response in
        if let error = response["error"] as? String {
          AppLogger.watchConnectivity.error("Failed to sync local sessions: \(error)")
        }
      },
      errorHandler: { error in
        AppLogger.watchConnectivity.error("Failed to send local sessions: \(error)")
      }
    )
  }

  private func pruneSyncedLocalSessions(_ context: [String: Any]) {
    guard let synced = context["syncedLocalSessions"] as? [String: Double] else { return }
    WatchLocalSessionStore.shared.remove(synced: synced, idleFor: 3600)
  }

  func startSession(for book: WatchBook, forDownload: Bool = false) async -> WatchBook? {
    if isReachable {
      let info = await withCheckedContinuation { continuation in
        startSessionWithCallback(for: book, forDownload: forDownload) { book in
          continuation.resume(returning: book)
        }
      }
      if let info { return info }
    }

    return await startDirectSession(for: book, forDownload: forDownload)
  }

  private func startDirectSession(for book: WatchBook, forDownload: Bool) async -> WatchBook? {
    let audiobookshelf = Audiobookshelf.shared
    guard let server = audiobookshelf.authentication.server else { return nil }

    AppLogger.watchConnectivity.info("Starting direct session for \(book.id), forDownload=\(forDownload)")

    if server.activeURL.routeKind < .remote {
      await server.checkRoutes()
    }

    do {
      let libraryItem: PlaySession.LibraryItem
      let sessionID: String?
      let sessionTracks: [AudioTrack]?
      let sessionCurrentTime: Double?

      if forDownload {
        if let podcastID = book.podcastID {
          libraryItem = .podcast(try await audiobookshelf.podcasts.fetch(id: podcastID))
        } else {
          libraryItem = .book(try await audiobookshelf.books.fetch(id: book.id))
        }
        sessionID = nil
        sessionTracks = nil
        sessionCurrentTime = nil
      } else {
        let playSession = try await audiobookshelf.sessions.start(
          itemID: book.itemID,
          episodeID: book.podcastID == nil ? nil : book.id,
          forceTranscode: true,
          sessionType: .watch,
          timeout: 30
        )
        libraryItem = playSession.libraryItem
        sessionID = playSession.id
        sessionTracks = playSession.audioTracks
        sessionCurrentTime = playSession.currentTime
      }

      let title: String
      let authorName: String?
      let coverURL: URL?
      let duration: Double
      let chapters: [WatchChapter]
      let itemTracks: [AudioTrack]

      switch libraryItem {
      case .book(let item):
        title = item.title
        authorName = item.authorName
        coverURL = item.coverURL()
        duration = item.duration
        chapters =
          item.chapters?.enumerated().map { index, chapter in
            WatchChapter(id: index, title: chapter.title, start: chapter.start, end: chapter.end)
          } ?? []
        itemTracks = item.tracks ?? []
      case .podcast(let podcast):
        guard let episode = podcast.media.episodes?.first(where: { $0.id == book.id }) else { return nil }
        title = episode.title
        authorName = podcast.title
        coverURL = podcast.coverURL()
        duration = episode.duration ?? 0
        chapters =
          episode.chapters?.enumerated().map { index, chapter in
            WatchChapter(id: index, title: chapter.title, start: chapter.start, end: chapter.end)
          } ?? []
        itemTracks = episode.audioTrack.map { [$0] } ?? []
      }

      let tracks = (sessionTracks ?? itemTracks).map { audioTrack in
        WatchTrack(
          index: audioTrack.index,
          duration: audioTrack.duration,
          size: audioTrack.metadata?.size,
          ext: audioTrack.metadata?.ext,
          url: directTrackURL(itemID: book.itemID, audioTrack: audioTrack, sessionID: sessionID, server: server),
          relativePath: nil
        )
      }

      return WatchBook(
        id: book.id,
        podcastID: book.podcastID,
        sessionID: sessionID,
        title: title,
        authorName: authorName,
        coverURL: coverURL?.appending(queryItems: [URLQueryItem(name: "width", value: "200")]),
        duration: duration,
        chapters: chapters,
        tracks: tracks,
        currentTime: progress[book.id] ?? sessionCurrentTime ?? 0
      )
    } catch {
      AppLogger.watchConnectivity.error("Failed to start direct session: \(error)")
      return nil
    }
  }

  private func directTrackURL(itemID: String, audioTrack: AudioTrack, sessionID: String?, server: Server) -> URL? {
    if let sessionID {
      return server.activeURL.appendingPathComponent("public/session/\(sessionID)/track/\(audioTrack.index)")
    }

    guard let ino = audioTrack.ino else { return nil }

    let token: String
    switch server.token {
    case .legacy(let value), .apiKey(let value):
      token = value
    case .bearer(let accessToken, _, _, _):
      token = accessToken
    }

    return server.activeURL
      .appendingPathComponent("api/items/\(itemID)/file/\(ino)/download")
      .appending(queryItems: [URLQueryItem(name: "token", value: token)])
  }

  private func startSessionWithCallback(
    for book: WatchBook,
    forDownload: Bool,
    completion: @escaping (WatchBook?) -> Void
  ) {
    AppLogger.watchConnectivity.info(
      "startSession called for \(book.id), forDownload=\(forDownload)"
    )

    guard let session = session else {
      AppLogger.watchConnectivity.error("Cannot start session - no WCSession instance")
      completion(nil)
      return
    }

    AppLogger.watchConnectivity.info(
      "Session state - isReachable: \(session.isReachable), activationState: \(session.activationState.rawValue)"
    )

    guard session.isReachable else {
      AppLogger.watchConnectivity.error("Cannot start session - session not reachable")
      completion(nil)
      return
    }

    AppLogger.watchConnectivity.info("Sending startSession message to iOS...")

    var message: [String: Any] = [
      "command": "startSession",
      "bookID": book.id,
      "forDownload": forDownload,
    ]
    message["podcastID"] = book.podcastID

    session.sendMessage(
      message,
      replyHandler: { response in
        AppLogger.watchConnectivity.info("Received reply from iOS")

        guard let book = self.makeBook(from: response) else {
          if let error = response["error"] as? String {
            AppLogger.watchConnectivity.error("Failed to start session: \(error)")
          }
          completion(nil)
          return
        }

        AppLogger.watchConnectivity.info("Started session for \(book.id)")
        completion(book)
      },
      errorHandler: { error in
        AppLogger.watchConnectivity.error("sendMessage error: \(error.localizedDescription)")
        completion(nil)
      }
    )
  }

  private func makeBook(from response: [String: Any]) -> WatchBook? {
    guard let id = response["id"] as? String,
      let title = response["title"] as? String,
      let duration = response["duration"] as? Double,
      let tracksData = response["tracks"] as? [[String: Any]],
      let chaptersData = response["chapters"] as? [[String: Any]]
    else {
      return nil
    }

    let tracks = tracksData.compactMap { dict -> WatchTrack? in
      guard let index = dict["index"] as? Int,
        let trackDuration = dict["duration"] as? Double
      else { return nil }
      let url = (dict["url"] as? String).flatMap { URL(string: $0) }
      return WatchTrack(
        index: index,
        duration: trackDuration,
        size: dict["size"] as? Int64,
        ext: dict["ext"] as? String,
        url: url,
        relativePath: nil
      )
    }

    let chapters = chaptersData.compactMap { dict -> WatchChapter? in
      guard let chapterID = dict["id"] as? Int,
        let chapterTitle = dict["title"] as? String,
        let start = dict["start"] as? Double,
        let end = dict["end"] as? Double
      else { return nil }
      return WatchChapter(id: chapterID, title: chapterTitle, start: start, end: end)
    }

    let coverURL = (response["coverURL"] as? String).flatMap { URL(string: $0) }
    let sessionID = response["sessionID"] as? String

    return WatchBook(
      id: id,
      podcastID: response["podcastID"] as? String,
      sessionID: sessionID,
      title: title,
      authorName: response["authorName"] as? String,
      coverURL: coverURL,
      duration: duration,
      chapters: chapters,
      tracks: tracks,
      currentTime: progress[id] ?? response["currentTime"] as? Double ?? 0
    )
  }

  private func handleDownloadRequest(_ userInfo: [String: Any]) {
    guard let payload = userInfo["book"] as? [String: Any], let book = makeBook(from: payload) else {
      AppLogger.watchConnectivity.error("Received invalid download request from iPhone")
      return
    }

    let sentAt = (userInfo["sentAt"] as? Double).map { Date(timeIntervalSince1970: $0) }
    let refreshOnly = userInfo["refreshOnly"] as? Bool ?? false

    AppLogger.watchConnectivity.info("Received download request for \(book.id), refreshOnly=\(refreshOnly)")

    pendingDownloadRequests += 1
    DownloadManager.shared.startDownload(
      for: book,
      downloadTracks: book.tracks,
      payloadSentAt: sentAt,
      refreshOnly: refreshOnly,
      onArmed: { [weak self] in
        guard let self else { return }
        pendingDownloadRequests -= 1
        completeBackgroundTasksIfNeeded()
      }
    )

    if !refreshOnly {
      sendDownloadStatus()
    }
  }
}

extension WatchConnectivityManager: WCSessionDelegate {
  func session(
    _ session: WCSession,
    activationDidCompleteWith activationState: WCSessionActivationState,
    error: Error?
  ) {
    if let error {
      AppLogger.watchConnectivity.error("Watch session activation failed: \(error)")
    } else {
      AppLogger.watchConnectivity.info(
        "Watch session activated with state: \(activationState.rawValue)"
      )

      if activationState == .activated {
        let context = session.receivedApplicationContext
        Task { @MainActor in
          handleContext(context)
          flushLocalSessions()
          sendDownloadStatus()
          completeBackgroundTasksIfNeeded()
        }
      }
    }
  }

  func sessionReachabilityDidChange(_ session: WCSession) {
    guard session.isReachable else { return }
    Task { @MainActor in
      flushLocalSessions()
      DownloadManager.shared.resumeIncompleteDownloads(bypassThrottle: true)
    }
  }

  func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
    Task { @MainActor in
      handleContext(applicationContext)
      if applicationContext["keepCurrentBook"] as? Bool ?? false {
        DownloadManager.shared.removeUnneededCopies()
      } else {
        DownloadManager.shared.removeIncomingFiles()
      }
      completeBackgroundTasksIfNeeded()
    }
  }

  func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
    Task { @MainActor in
      switch userInfo["command"] as? String {
      case "downloadBook":
        handleDownloadRequest(userInfo)
      case "complication":
        handleComplicationUpdate(userInfo)
      case "cover":
        storeCover(userInfo)
      default:
        break
      }
      completeBackgroundTasksIfNeeded()
    }
  }

  nonisolated func session(_ session: WCSession, didReceive file: WCSessionFile) {
    guard let metadata = file.metadata,
      let path = metadata["path"] as? String
    else { return }

    let result = Result { try DownloadManager.storeIncomingFile(file.fileURL, path: path) }

    Task { @MainActor in
      if case .failure(let error) = result {
        AppLogger.watchConnectivity.error("Failed to store \(path): \(error)")
      }
      if let payload = metadata["book"] as? [String: Any], let book = makeBook(from: payload) {
        DownloadManager.shared.finishCopyIfComplete(book)
      }
      completeBackgroundTasksIfNeeded()
    }
  }

  func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
    Task { @MainActor in
      handleMessage(message)
    }
  }

  private func handleContext(_ context: [String: Any]) {
    pruneSyncedLocalSessions(context)

    hasCurrentBook = context["hasCurrentBook"] as? Bool ?? false
    playbackRate = context["playbackRate"] as? Float ?? 1.0
    chapterProgress = context["chapterProgress"] as? Double
    updateCurrentBook(context["currentBook"] as? [String: Any])
    updatePhonePlayback(context["nowPlaying"] as? [String: Any])

    let continueListeningData = context["continueListening"] as? [[String: Any]] ?? []
    handleContinueListening(continueListeningData)

    let progressData = context["progress"] as? [String: Double] ?? [:]
    let updatedAtData = context["progressUpdatedAt"] as? [String: Double] ?? [:]
    handleProgress(progressData, updatedAt: updatedAtData)

    copyingBook = (context["copyingBook"] as? [String: Any]).flatMap { makeBook(from: $0) }

    let homeSectionsData = context["homeSections"] as? [[String: Any]] ?? []
    homeSections = homeSectionsData.compactMap { dict in
      guard let id = dict["id"] as? String,
        let name = dict["name"] as? String,
        let count = dict["count"] as? Int
      else { return nil }
      return WatchHomeSection(id: id, name: name, count: count)
    }

    handleConnection(context["connection"] as? Data)

    if let forward = context["skipForwardInterval"] as? Double {
      skipForwardInterval = forward
    }

    if let backward = context["skipBackwardInterval"] as? Double {
      skipBackwardInterval = backward
    }
  }

  private func handleConnection(_ data: Data?) {
    let authentication = Audiobookshelf.shared.authentication

    guard let data, let connection = try? JSONDecoder().decode(Connection.self, from: data) else {
      connectionData = nil
      if let serverID = authentication.server?.id {
        authentication.removeServer(serverID)
        ImagePipeline.shared = .watch(customHeaders: nil)
      }
      return
    }

    guard data != connectionData else { return }
    connectionData = data
    if let current = authentication.server, current.id != connection.id {
      authentication.removeServer(current.id)
    }
    authentication.restoreConnection(connection)
    ImagePipeline.shared = .watch(customHeaders: connection.customHeaders)
    Task { await authentication.server?.checkRoutes() }
  }

  private func storeCover(_ userInfo: [String: Any]) {
    guard let url = (userInfo["url"] as? String).flatMap({ URL(string: $0) }),
      let data = userInfo["data"] as? Data
    else { return }

    ImagePipeline.shared.cache.storeCachedData(data, for: ImageRequest(url: url))

    if let book = copyingBook, book.coverURL == url {
      copyingBook = book
    }
  }

  private func handleMessage(_ message: [String: Any]) {
    if message["command"] as? String == "downloadBook" {
      handleDownloadRequest(message)
    }
  }

  private func handleContinueListening(_ data: [[String: Any]]) {
    let books = data.compactMap { dict -> WatchBook? in
      let currentTime = progress[dict["id"] as? String ?? ""] ?? 0
      return WatchBook(dictionary: dict, currentTime: currentTime)
    }

    continueListeningBooks = books
    persistBooks(books)
    updateComplication()
  }

  private func handleProgress(_ data: [String: Double], updatedAt: [String: Double]) {
    var updatedBooks = continueListeningBooks

    for (bookID, currentTime) in data {
      guard let remoteUpdatedAt = updatedAt[bookID],
        remoteUpdatedAt > progressUpdatedAt[bookID] ?? 0
      else { continue }

      progressUpdatedAt[bookID] = remoteUpdatedAt
      progress[bookID] = currentTime

      if let index = updatedBooks.firstIndex(where: { $0.id == bookID }) {
        updatedBooks[index].currentTime = currentTime
      }

      LocalBookStorage.shared.updateProgress(for: bookID, currentTime: currentTime)
    }

    continueListeningBooks = updatedBooks
    persistBooks(continueListeningBooks)
    updateComplication()
  }

  private func handleComplicationUpdate(_ userInfo: [String: Any]) {
    if let rate = userInfo["playbackRate"] as? Float {
      playbackRate = rate
    }
    if updatePhonePlayback(userInfo["nowPlaying"] as? [String: Any]) {
      updateCurrentBook(userInfo["currentBook"] as? [String: Any])
    }
    handleProgress(
      userInfo["progress"] as? [String: Double] ?? [:],
      updatedAt: userInfo["progressUpdatedAt"] as? [String: Double] ?? [:]
    )
  }

  private func updateCurrentBook(_ dictionary: [String: Any]?) {
    currentBook = dictionary.flatMap { WatchBook(dictionary: $0) }
    currentBookChapterStarts = dictionary?["chapterStarts"] as? [Double] ?? []
    currentBookChapterTitles = dictionary?["chapterTitles"] as? [String] ?? []
  }

  @discardableResult
  private func updatePhonePlayback(_ dictionary: [String: Any]?) -> Bool {
    let latestPhonePlayback = dictionary.flatMap { PhonePlayback(dictionary: $0) }
    guard (latestPhonePlayback?.savedAt ?? .distantFuture) >= (phonePlayback?.savedAt ?? .distantPast) else {
      return false
    }

    phonePlayback = latestPhonePlayback
    return true
  }

  func updateComplication() {
    if PlayerManager.shared.isPlayingOnWatch {
      return
    }

    if var book = currentBook ?? continueListeningBooks.first {
      book.currentTime = progress[book.id] ?? book.currentTime
      let playback = phonePlayback?.bookID == book.id && phonePlayback?.isPlaying == true ? phonePlayback : nil
      let isCurrentBook = book.id == currentBook?.id
      let chapterStarts = isCurrentBook ? currentBookChapterStarts : book.chapters.map(\.start)
      let chapterTitles = isCurrentBook ? currentBookChapterTitles : book.chapters.map(\.title)
      let state = WatchComplicationState(
        bookTitle: book.title,
        progress: book.progress,
        chapterProgress: chapterProgress,
        currentTime: playback?.currentTime ?? book.currentTime,
        duration: book.duration,
        isPlaying: playback?.isPlaying ?? false,
        savedAt: playback?.savedAt,
        playbackRate: Double(playbackRate),
        chapterStarts: chapterStarts.isEmpty ? nil : chapterStarts,
        playbackExpiresAt: playback?.savedAt.addingTimeInterval(phonePlaybackMaxAge),
        bookID: book.id,
        chapterTitles: chapterTitles.isEmpty ? nil : chapterTitles
      )
      WatchComplicationStorage.save(state)
      updateComplicationCover(bookID: book.id, coverURL: book.coverURL)
    } else {
      WatchComplicationStorage.clear()
    }
    WidgetCenter.shared.reloadAllTimelines()
  }

  func updateComplicationCover(bookID: String, coverURL: URL?) {
    guard let coverURL, loadingCoverBookID != bookID, !WatchComplicationStorage.hasCover(for: bookID) else { return }

    loadingCoverBookID = bookID
    Task {
      defer { loadingCoverBookID = nil }

      let request = ImageRequest(
        url: coverURL,
        processors: [ImageProcessors.Resize(size: CGSize(width: 100, height: 100), unit: .pixels, crop: true)]
      )
      do {
        let image = try await ImagePipeline.shared.image(for: request)
        guard let data = image.jpegData(compressionQuality: 0.8) else { return }
        WatchComplicationStorage.saveCover(data, for: bookID)
      } catch {
        AppLogger.watchConnectivity.error("Failed to load complication cover for \(bookID): \(error)")
        return
      }

      WidgetCenter.shared.reloadAllTimelines()
    }
  }

}
