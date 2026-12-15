import API
import Foundation
import Models
import SwiftData

final class StoragePreferencesViewModel: StoragePreferencesView.Model {
  private let storageManager = StorageManager.shared

  override func onAppear() {
    canDownloadToWatch = WatchConnectivityManager.shared.canDownloadToWatch

    Task {
      await loadStorageInfo()
    }
  }

  override func onClearDownloadsTapped() {
    showDownloadConfirmation = true
  }

  override func onKeepOfflineChanged() {
    KeepOfflineManager.shared.reconcile()
    KeepOfflineManager.shared.downloadQueuedBooks()
  }

  override func onKeepCurrentBookOnWatchChanged() {
    WatchConnectivityManager.shared.copyCurrentBook()
    WatchConnectivityManager.shared.updateContext()
  }

  override func onClearCacheTapped() {
    showCacheConfirmation = true
  }

  override func onConfirmClearDownloads() {
    Task {
      isLoading = true
      let currentBookID = PlayerManager.shared.current?.id
      let servers = Audiobookshelf.shared.authentication.servers

      for server in servers.values {
        guard let context = try? ModelContextProvider.shared.context(for: server.id) else { continue }

        if let books = try? context.fetch(FetchDescriptor<LocalBook>()) {
          for book in books where book.bookID != currentBookID {
            NarrationImporter.shared.removeNarration(from: book)
            context.delete(book)
          }
        }

        if let requests = try? context.fetch(FetchDescriptor<DownloadRequest>()) {
          for request in requests {
            context.delete(request)
          }
        }

        if let podcasts = try? context.fetch(FetchDescriptor<LocalPodcast>()) {
          for podcast in podcasts
          where !podcast.episodes.contains(where: { $0.episodeID == currentBookID }) {
            context.delete(podcast)
          }
        }

        try? context.save()
      }

      await DownloadManager.shared.deleteAllServerData()

      try? await Task.sleep(for: .seconds(0.5))
      await loadStorageInfo()
      Toast(success: "All downloads cleared").show()
    }
  }

  override func onConfirmClearCache() {
    Task {
      isLoading = true
      await storageManager.clearImageCache()
      try? await Task.sleep(for: .seconds(0.5))
      await loadStorageInfo()
      Toast(success: "Image cache cleared").show()
    }
  }

  override func onRemoveDownload(bookID: String, serverID: String) {
    if serverID == Audiobookshelf.shared.authentication.server?.id {
      DownloadManager.shared.deleteDownload(for: bookID)
    } else {
      guard let appGroupURL = FileManager.default.appGroupContainerURL else { return }

      let serverDir = appGroupURL.appendingPathComponent(serverID)
      try? FileManager.default.removeItem(
        at: serverDir.appendingPathComponent("audiobooks").appendingPathComponent(bookID)
      )
      try? FileManager.default.removeItem(
        at: serverDir.appendingPathComponent("ebooks").appendingPathComponent(bookID)
      )

      if let context = try? ModelContextProvider.shared.context(for: serverID) {
        let predicate = #Predicate<LocalBook> { $0.bookID == bookID }
        if let book = try? context.fetch(FetchDescriptor<LocalBook>(predicate: predicate)).first {
          context.delete(book)
          try? context.save()
        }
      }
    }

    Task {
      await loadStorageInfo()
    }
  }

  private func loadStorageInfo() async {
    isLoading = true

    let total = await storageManager.getTotalStorageUsed()
    let downloads = await storageManager.getDownloadedContentSize()
    let cache = await storageManager.getImageCacheSize()
    let breakdown = await computeContentBreakdown()

    totalSize = total.formattedByteSize
    downloadSize = downloads.formattedByteSize
    cacheSize = cache.formattedByteSize

    audiobooksBytes = breakdown.audiobooksBytes
    audiobooksCount = breakdown.audiobooksCount
    ebooksBytes = breakdown.ebooksBytes
    ebooksCount = breakdown.ebooksCount
    podcastsBytes = breakdown.podcastsBytes
    podcastsCount = breakdown.podcastsCount
    databaseBytes = breakdown.databaseBytes
    imageCacheBytes = cache
    totalBytes = total

    serverDownloads = buildServerDownloads()

    isLoading = false
  }

  private func computeContentBreakdown() async -> (
    audiobooksBytes: Int64, audiobooksCount: Int, ebooksBytes: Int64, ebooksCount: Int,
    podcastsBytes: Int64, podcastsCount: Int, databaseBytes: Int64
  ) {
    guard let appGroupURL = FileManager.default.appGroupContainerURL else {
      return (0, 0, 0, 0, 0, 0, 0)
    }

    var audiobooksBytes: Int64 = 0
    var audiobooksCount = 0
    var ebooksBytes: Int64 = 0
    var ebooksCount = 0
    var podcastsBytes: Int64 = 0
    var podcastsCount = 0
    var databaseBytes: Int64 = 0

    let servers =
      (try? FileManager.default.contentsOfDirectory(
        at: appGroupURL,
        includingPropertiesForKeys: [.isDirectoryKey],
        options: [.skipsHiddenFiles]
      )) ?? []

    for server in servers {
      let audiobooksDir = server.appendingPathComponent("audiobooks")
      let ebooksDir = server.appendingPathComponent("ebooks")

      if let books = try? FileManager.default.contentsOfDirectory(at: audiobooksDir, includingPropertiesForKeys: nil) {
        for book in books {
          let size = book.directorySize
          if size > 0 {
            audiobooksBytes += size
            audiobooksCount += 1
          }
        }
      }

      if let books = try? FileManager.default.contentsOfDirectory(at: ebooksDir, includingPropertiesForKeys: nil) {
        for book in books {
          let size = book.directorySize
          if size > 0 {
            ebooksBytes += size
            ebooksCount += 1
          }
        }
      }

      let episodesDir = server.appendingPathComponent("episodes")
      if let podcasts = try? FileManager.default.contentsOfDirectory(at: episodesDir, includingPropertiesForKeys: nil) {
        for podcast in podcasts {
          let episodes =
            (try? FileManager.default.contentsOfDirectory(at: podcast, includingPropertiesForKeys: nil)) ?? []
          for episode in episodes {
            let size = episode.directorySize
            if size > 0 {
              podcastsBytes += size
              podcastsCount += 1
            }
          }
        }
      }

      let files =
        (try? FileManager.default.contentsOfDirectory(at: server, includingPropertiesForKeys: [.fileSizeKey])) ?? []
      for file in files where file.lastPathComponent.hasPrefix("AudiobookshelfData.sqlite") {
        let values = try? file.resourceValues(forKeys: [.fileSizeKey])
        databaseBytes += Int64(values?.fileSize ?? 0)
      }
    }

    return (
      audiobooksBytes, audiobooksCount, ebooksBytes, ebooksCount, podcastsBytes, podcastsCount, databaseBytes
    )
  }

  private func buildServerDownloads() -> [StoragePreferencesView.ServerDownloads] {
    let servers = Audiobookshelf.shared.authentication.servers
    guard let appGroupURL = FileManager.default.appGroupContainerURL else { return [] }

    let sortedServers = servers.values.sorted {
      ($0.alias ?? $0.baseURL.host() ?? $0.id) < ($1.alias ?? $1.baseURL.host() ?? $1.id)
    }

    var result: [StoragePreferencesView.ServerDownloads] = []

    for server in sortedServers {
      let serverDir = appGroupURL.appendingPathComponent(server.id)
      let context = try? ModelContextProvider.shared.context(for: server.id)

      var bookIDs = Set<String>()
      let audiobooksDir = serverDir.appendingPathComponent("audiobooks")
      let ebooksDir = serverDir.appendingPathComponent("ebooks")

      if let dirs = try? FileManager.default.contentsOfDirectory(at: audiobooksDir, includingPropertiesForKeys: nil) {
        for dir in dirs where dir.directorySize > 0 {
          bookIDs.insert(dir.lastPathComponent)
        }
      }
      if let dirs = try? FileManager.default.contentsOfDirectory(at: ebooksDir, includingPropertiesForKeys: nil) {
        for dir in dirs where dir.directorySize > 0 {
          bookIDs.insert(dir.lastPathComponent)
        }
      }

      guard !bookIDs.isEmpty else { continue }

      let bookRows: [StoragePreferencesView.DownloadedBook] = bookIDs.sorted().map { bookID in
        let size = bookSize(bookID: bookID, serverID: server.id, appGroupURL: appGroupURL)
        let (title, author) = bookMetadata(bookID: bookID, context: context)
        return StoragePreferencesView.DownloadedBook(
          id: bookID,
          serverID: server.id,
          title: title,
          author: author,
          size: size.formattedByteSize
        )
      }

      let name = server.alias ?? server.baseURL.host() ?? server.id
      result.append(StoragePreferencesView.ServerDownloads(id: server.id, name: name, books: bookRows))
    }

    return result
  }

  private func bookMetadata(bookID: String, context: ModelContext?) -> (String, String?) {
    guard let context else { return (bookID, nil) }
    let predicate = #Predicate<LocalBook> { $0.bookID == bookID }
    let descriptor = FetchDescriptor<LocalBook>(predicate: predicate)
    guard let book = try? context.fetch(descriptor).first else { return (bookID, nil) }
    return (book.title, book.authors.first?.name)
  }

  private func bookSize(bookID: String, serverID: String, appGroupURL: URL?) -> Int64 {
    guard let appGroupURL else { return 0 }

    let serverDir = appGroupURL.appendingPathComponent(serverID)
    let audiobookDir = serverDir.appendingPathComponent("audiobooks").appendingPathComponent(bookID)
    let ebookDir = serverDir.appendingPathComponent("ebooks").appendingPathComponent(bookID)

    return audiobookDir.directorySize + ebookDir.directorySize
  }

}
