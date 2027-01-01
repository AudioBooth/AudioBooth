import API
import Foundation
import Logging

final class UploadViewModel: UploadView.Model {
  private let audiobookshelf = Audiobookshelf.shared
  private let libraryID: String?
  private var didLoad = false

  /// Security-scoped URLs from the file importer; kept open until the upload finishes or the screen goes away.
  private var accessedURLs: [URL] = []

  /// Used when the server is too old to list its providers.
  private static let fallbackProviders = [
    MetadataProvider(value: "google", text: "Google Books"),
    MetadataProvider(value: "openlibrary", text: "Open Library"),
    MetadataProvider(value: "itunes", text: "iTunes"),
    MetadataProvider(value: "audible", text: "Audible.com"),
  ]

  init() {
    let library = Audiobookshelf.shared.libraries.current
    libraryID = library?.id
    super.init(
      isLoading: true,
      libraryName: library?.name ?? "",
      mediaType: library?.mediaType ?? .book
    )
  }

  override func onDisappear() {
    // Uploads keep running if the sheet is closed mid-way, so only release file access when idle.
    guard !isUploading else { return }
    releaseAccessedURLs()
  }

  // MARK: - Loading

  override func onAppear() {
    guard !didLoad || loadError != nil else { return }
    didLoad = true

    Task {
      await loadDestination()
    }
  }

  private func loadDestination() async {
    guard let libraryID else {
      isLoading = false
      loadError = String(localized: "Select a library before uploading.")
      return
    }

    isLoading = true
    loadError = nil

    do {
      let destination = try await audiobookshelf.uploads.fetchDestination(libraryID: libraryID)
      libraryName = destination.name
      mediaType = destination.mediaType
      folders = destination.folders
      selectedFolderID = selectedFolderID ?? destination.folders.first?.id

      if destination.folders.isEmpty {
        loadError = String(localized: "This library has no folders to upload into.")
      }

      if destination.mediaType == .book {
        let fetched = (try? await audiobookshelf.uploads.fetchBookProviders()) ?? []
        providers = fetched.isEmpty ? Self.fallbackProviders : fetched
        if let provider = destination.provider, providers.contains(where: { $0.value == provider }) {
          selectedProvider = provider
        } else {
          selectedProvider = providers.first?.value ?? "google"
        }
      }
    } catch {
      AppLogger.viewModel.error("Failed to load upload destination: \(error)")
      loadError = error.localizedDescription
    }

    isLoading = false
  }

  // MARK: - Files

  override func onFilesPicked(_ urls: [URL]) {
    pickerError = nil
    isFinished = false
    releaseAccessedURLs()

    var picked: [UploadGrouping.PickedFile] = []
    for url in urls {
      if url.startAccessingSecurityScopedResource() {
        accessedURLs.append(url)
      }

      if url.hasDirectoryPath || isDirectory(url) {
        picked.append(contentsOf: files(inFolder: url))
      } else if let file = uploadFile(at: url) {
        picked.append(.init(file: file, relativePath: file.filename))
      }
    }

    let result = UploadGrouping.group(picked, mediaType: mediaType)
    items = result.groups.map {
      UploadView.Item(title: $0.title, author: $0.author, series: $0.series, sequence: $0.sequence, files: $0.files)
    }
    ignoredFiles = result.ignoredFiles

    if items.isEmpty {
      pickerError = String(localized: "No audio files were found in the selection.")
    }
  }

  override func onRemoveItem(_ item: UploadView.Item) {
    items.removeAll { $0.id == item.id }
  }

  /// Lists files under `folder`, with paths that include the folder name itself
  /// (like the browser's `webkitRelativePath`), so `Title/01.mp3` yields the title.
  private func files(inFolder folder: URL) -> [UploadGrouping.PickedFile] {
    let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey]
    guard
      let enumerator = FileManager.default.enumerator(
        at: folder,
        includingPropertiesForKeys: keys,
        options: [.skipsHiddenFiles, .skipsPackageDescendants]
      )
    else { return [] }

    let base = folder.standardizedFileURL.pathComponents
    var result: [UploadGrouping.PickedFile] = []

    for case let url as URL in enumerator {
      guard let file = uploadFile(at: url) else { continue }
      let components = url.standardizedFileURL.pathComponents.dropFirst(base.count)
      let relativePath = ([folder.lastPathComponent] + components).joined(separator: "/")
      result.append(.init(file: file, relativePath: relativePath))
    }

    return result.sorted {
      $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending
    }
  }

  private func uploadFile(at url: URL) -> UploadFile? {
    let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
    guard values?.isRegularFile ?? true else { return nil }
    return UploadFile(url: url, filename: url.lastPathComponent, size: Int64(values?.fileSize ?? 0))
  }

  private func isDirectory(_ url: URL) -> Bool {
    (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
  }

  private func releaseAccessedURLs() {
    for url in accessedURLs {
      url.stopAccessingSecurityScopedResource()
    }
    accessedURLs = []
  }

  // MARK: - Metadata

  override func onBeginMatch(_ item: UploadView.Item) {
    matchTitle = item.title
    matchAuthor = item.author
    matchResults = []
    searchError = nil
    matchingItem = item
    onSearchMetadata()
  }

  override func onSearchMetadata() {
    let title = matchTitle
    let author = matchAuthor

    Task {
      isSearching = true
      searchError = nil
      do {
        matchResults = try await search(title: title, author: author)
        if matchResults.isEmpty {
          searchError = String(localized: "No results. Try a different title or provider.")
        }
      } catch {
        AppLogger.viewModel.error("Metadata search failed: \(error)")
        matchResults = []
        searchError = error.localizedDescription
      }
      isSearching = false
    }
  }

  override func onApplyMatch(_ match: MetadataMatch) {
    guard let item = matchingItem else { return }
    apply(match, to: item)
    matchingItem = nil
  }

  /// Like the web's "auto fetch": takes the best (first) result for each item.
  override func onAutoMatchAll() {
    let pending = items.filter { $0.status != .uploaded }

    Task {
      for item in pending {
        item.isMatching = true
        do {
          if let best = try await search(title: item.title, author: item.author).first {
            apply(best, to: item)
          } else {
            item.matchNote = String(localized: "No metadata found.")
          }
        } catch {
          item.matchNote = String(localized: "Metadata search failed: \(error.localizedDescription)")
        }
        item.isMatching = false
      }
    }
  }

  private func search(title: String, author: String) async throws -> [MetadataMatch] {
    guard !title.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }

    switch mediaType {
    case .book:
      return try await audiobookshelf.uploads.searchBooks(
        title: title,
        author: author,
        provider: selectedProvider
      )
    case .podcast:
      return try await audiobookshelf.uploads.searchPodcasts(term: title)
    }
  }

  private func apply(_ match: MetadataMatch, to item: UploadView.Item) {
    if let title = match.title, !title.isEmpty {
      item.title = title
    }
    if mediaType == .book {
      if let author = match.author, !author.isEmpty {
        item.author = author
      }
      // Same as the web: the match decides the series, clearing it when there is none.
      item.series = match.series ?? ""
      item.sequence = match.series == nil ? "" : (match.sequence ?? "")
    }
    item.matchNote = nil
  }

  // MARK: - Upload

  override func onStartUpload() {
    guard
      let libraryID,
      let folderID = selectedFolderID,
      let folder = folders.first(where: { $0.id == folderID })
    else { return }

    let queue = items.filter { $0.status != .uploaded }
    let mediaType = mediaType

    Task {
      isUploading = true
      isFinished = false

      for item in queue {
        await upload(item, libraryID: libraryID, folder: folder, mediaType: mediaType)
      }

      isUploading = false
      isFinished = true
    }
  }

  private func upload(
    _ item: UploadView.Item,
    libraryID: String,
    folder: UploadDestination.Folder,
    mediaType: Library.MediaType
  ) async {
    let title = item.title.trimmingCharacters(in: .whitespaces)
    let author = item.author.trimmingCharacters(in: .whitespaces)
    let series = item.series.trimmingCharacters(in: .whitespaces)
    // The server reads the series position from the title folder (`Vol. 1 - Title`), and only
    // when the book sits in a series folder, so the prefix is added only in that case.
    let sequence = series.isEmpty ? "" : item.sequence.trimmingCharacters(in: .whitespaces)
    let folderTitle = UploadGrouping.folderTitle(title: title, sequence: sequence)

    // Skip items whose folder already exists, as the web does.
    item.status = .checking
    let directory = Self.directory(title: folderTitle, author: author, series: series, mediaType: mediaType)
    do {
      let check = try await audiobookshelf.uploads.existingItem(directory: directory, folderPath: folder.fullPath)
      if check.exists {
        if let existing = check.libraryItemTitle {
          item.status = .skipped(String(localized: "Already in the library as “\(existing)”"))
        } else {
          item.status = .skipped(String(localized: "Folder already exists: \(directory)"))
        }
        return
      }
    } catch {
      AppLogger.viewModel.warning("Upload path check failed, uploading anyway: \(error)")
    }

    item.status = .uploading(0)
    let request = UploadItem(
      title: folderTitle,
      author: author.isEmpty ? nil : author,
      series: series.isEmpty ? nil : series,
      files: item.files
    )

    do {
      try await audiobookshelf.uploads.upload(
        request,
        libraryID: libraryID,
        folderID: folder.id,
        mediaType: mediaType
      ) { progress in
        Task { @MainActor in
          // Progress callbacks can arrive after completion; never move a finished item backwards.
          if case .uploading = item.status {
            item.status = .uploading(progress)
          }
        }
      }
      item.status = .uploaded
    } catch {
      AppLogger.viewModel.error("Upload failed for \(title): \(error)")
      item.status = .failed(error.localizedDescription)
    }
  }

  /// `Author/Series/Title` (or `Title` for podcasts), sanitized the same way the server names folders.
  private static func directory(title: String, author: String, series: String, mediaType: Library.MediaType) -> String {
    let parts = mediaType == .podcast ? [title] : [author, series, title]
    return
      parts
      .filter { !$0.isEmpty }
      .map(UploadService.sanitizeFilename)
      .joined(separator: "/")
  }
}
