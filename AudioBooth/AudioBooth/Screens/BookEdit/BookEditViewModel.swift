import API
import Foundation
import Logging
import UIKit

final class BookEditViewModel: BookEditView.Model {
  private var editService: ItemEditService { Audiobookshelf.shared.itemEdit }
  private var booksService: BooksService { Audiobookshelf.shared.books }
  private var miscService: MiscService { Audiobookshelf.shared.misc }

  /// Called after any change is saved on the server, so the caller can refresh.
  private let onBookChanged: () -> Void

  private var didLoadProviders = false

  init(bookID: String, onBookChanged: @escaping () -> Void = {}) {
    self.onBookChanged = onBookChanged
    super.init(bookID: bookID)
  }

  override func onAppear() {
    Task {
      await loadBook(resetSearchFields: true)
      await loadProviders()
    }
  }

  // MARK: - Loading

  private func loadBook(resetSearchFields: Bool = false) async {
    if form == DetailsForm() {
      isLoading = true
    }

    do {
      let book = try await booksService.fetch(id: bookID)
      apply(book, resetSearchFields: resetSearchFields)
      loadError = nil
    } catch {
      AppLogger.viewModel.error("Failed to load book for editing: \(error)")
      loadError = String(localized: "Failed to load book details. Please check your connection and try again.")
    }

    isLoading = false
  }

  private func apply(_ book: Book, resetSearchFields: Bool) {
    let metadata = book.media.metadata

    let loadedForm = DetailsForm(
      title: metadata.title,
      subtitle: metadata.subtitle ?? "",
      authors: (metadata.authors ?? []).map { Entry(serverID: $0.id, name: $0.name) },
      narrators: (metadata.narrators ?? []).map { Entry(name: $0) },
      series: (metadata.series ?? []).map { Entry(serverID: $0.id, name: $0.name, sequence: $0.sequence) },
      genres: (metadata.genres ?? []).map { Entry(name: $0) },
      tags: (book.media.tags ?? []).map { Entry(name: $0) },
      publishedYear: metadata.publishedYear ?? "",
      publisher: metadata.publisher ?? "",
      description: DescriptionFormat.plainText(fromHTML: metadata.description ?? ""),
      language: metadata.language ?? "",
      isbn: metadata.isbn ?? "",
      asin: metadata.asin ?? "",
      explicit: metadata.explicit ?? false,
      abridged: metadata.abridged ?? false
    )
    form = loadedForm
    originalForm = loadedForm

    coverURL = book.coverURL(raw: true)
    localImages = (book.libraryFiles ?? [])
      .filter { $0.fileType == .image }
      .map { LocalImage(ino: $0.ino, filename: $0.metadata.filename, path: $0.metadata.path) }

    if resetSearchFields {
      let author = metadata.authors?.first?.name ?? metadata.authorName ?? ""
      coverSearchTitle = metadata.title
      coverSearchAuthor = author
      matchTitle = metadata.title
      matchAuthor = author
    }
  }

  private func loadProviders() async {
    guard !didLoadProviders else { return }

    do {
      let providers = try await editService.fetchProviders()
      didLoadProviders = true
      if !providers.covers.isEmpty {
        coverProviders = providers.covers
      }
      if !providers.books.isEmpty {
        matchProviders = providers.books
      }
    } catch {
      // Older servers don't expose the providers endpoint; the built-in list is used instead.
      AppLogger.viewModel.info("Using fallback metadata providers: \(error)")
    }

    if !coverProviders.contains(where: { $0.value == coverProvider }), let first = coverProviders.first {
      coverProvider = first.value
    }
    if !matchProviders.contains(where: { $0.value == matchProvider }), let first = matchProviders.first {
      matchProvider = first.value
    }
  }

  /// Runs a server change, then reloads the book and notifies the caller.
  private func perform(_ operation: @escaping () async throws -> Void) {
    guard !isBusy else { return }
    isBusy = true

    Task {
      do {
        try await operation()
        await loadBook()
        onBookChanged()
      } catch {
        AppLogger.viewModel.error("Failed to edit book: \(error)")
        errorMessage = error.localizedDescription
      }
      isBusy = false
    }
  }

  // MARK: - Details

  override func onSaveDetails() {
    let update = makeUpdate(from: form)
    perform { [editService, bookID] in
      try await editService.updateMetadata(itemID: bookID, update: update)
    }
  }

  private func makeUpdate(from form: DetailsForm) -> BookMetadataUpdate {
    var update = BookMetadataUpdate()
    update.title = form.title.trimmed
    update.subtitle = form.subtitle.trimmed
    update.authors = form.authors.nonEmpty.map {
      BookMetadataUpdate.Person(existingID: $0.serverID, name: $0.name.trimmed)
    }
    update.narrators = form.narrators.nonEmpty.map(\.name.trimmed)
    update.series = form.series.nonEmpty.map {
      BookMetadataUpdate.Series(existingID: $0.serverID, name: $0.name.trimmed, sequence: $0.sequence.trimmed)
    }
    update.genres = form.genres.nonEmpty.map(\.name.trimmed)
    update.tags = form.tags.nonEmpty.map(\.name.trimmed)
    update.publishedYear = form.publishedYear.trimmed
    update.publisher = form.publisher.trimmed
    // Only send the description when it was edited, so untouched HTML (bold, links) is kept as is.
    if form.description.trimmed != originalForm.description.trimmed {
      update.description = DescriptionFormat.html(fromPlainText: form.description.trimmed)
    }
    update.language = form.language.trimmed
    update.isbn = form.isbn.trimmed
    update.asin = form.asin.trimmed
    update.explicit = form.explicit
    update.abridged = form.abridged
    return update
  }

  // MARK: - Cover

  override func onSearchCovers() {
    let title = coverSearchTitle
    guard !title.trimmed.isEmpty else { return }

    isSearchingCovers = true
    coverSearchError = nil

    Task {
      do {
        let results = try await editService.searchCovers(
          title: title,
          author: coverSearchAuthor,
          provider: coverProvider
        )
        coverResults = results
        if results.isEmpty {
          coverSearchError = String(localized: "No covers found.")
        }
      } catch {
        coverResults = []
        coverSearchError = error.localizedDescription
      }
      isSearchingCovers = false
    }
  }

  override func onSelectCover(_ url: URL) {
    perform { [editService, bookID] in
      try await editService.setCover(itemID: bookID, from: url)
    }
  }

  override func onSelectLocalImage(_ image: LocalImage) {
    perform { [editService, bookID] in
      try await editService.setCover(itemID: bookID, serverPath: image.path)
    }
  }

  override func onUploadCover(_ data: Data) {
    // Re-encode as JPEG so formats the server may not accept (such as HEIC) still work.
    guard let jpeg = UIImage(data: data)?.jpegData(compressionQuality: 0.9) else {
      errorMessage = String(localized: "Unable to read the selected image.")
      return
    }

    perform { [editService, bookID] in
      try await editService.uploadCover(
        itemID: bookID,
        imageData: jpeg,
        filename: "cover.jpg",
        mimeType: "image/jpeg"
      )
    }
  }

  override func onSetCoverFromURL(_ urlString: String) {
    guard let url = URL(string: urlString.trimmed), let scheme = url.scheme?.lowercased(),
      scheme == "http" || scheme == "https"
    else {
      errorMessage = String(localized: "Enter a valid http or https URL.")
      return
    }
    onSelectCover(url)
  }

  override func onRemoveCover() {
    perform { [editService, bookID] in
      try await editService.removeCover(itemID: bookID)
    }
  }

  override func loadLocalImage(_ image: LocalImage) async -> UIImage? {
    guard let data = try? await miscService.fetchLibraryFile(itemID: bookID, ino: image.ino) else { return nil }
    return UIImage(data: data)
  }

  // MARK: - Match

  override func onSearchMatches() {
    let title = matchTitle
    guard !title.trimmed.isEmpty else { return }

    isSearchingMatches = true
    matchSearchError = nil

    Task {
      do {
        let results = try await editService.searchMatches(
          itemID: bookID,
          title: title,
          author: matchAuthor,
          provider: matchProvider
        )
        matchResults = results
        if results.isEmpty {
          matchSearchError = String(localized: "No matches found.")
        }
      } catch {
        matchResults = []
        matchSearchError = error.localizedDescription
      }
      isSearchingMatches = false
    }
  }

  override func onApplyMatch(_ match: BookMatch, fields: Set<MatchField>) {
    let update = makeUpdate(from: match, fields: fields)
    let coverURL = fields.contains(.cover) ? match.coverURL : nil

    perform { [editService, bookID] in
      if let coverURL {
        try await editService.setCover(itemID: bookID, from: coverURL)
      }
      if !update.isEmpty {
        try await editService.updateMetadata(itemID: bookID, update: update)
      }
    }
    selectedTab = .details
  }

  private func makeUpdate(from match: BookMatch, fields: Set<MatchField>) -> BookMetadataUpdate {
    // Reuse server IDs for authors and series that already exist on this book.
    let authorIDs = Dictionary(
      originalForm.authors.compactMap { entry in entry.serverID.map { (entry.name.lowercased(), $0) } },
      uniquingKeysWith: { first, _ in first }
    )
    let seriesIDs = Dictionary(
      originalForm.series.compactMap { entry in entry.serverID.map { (entry.name.lowercased(), $0) } },
      uniquingKeysWith: { first, _ in first }
    )

    var update = BookMetadataUpdate()
    for field in fields {
      switch field {
      case .cover:
        break
      case .title:
        update.title = match.title
      case .subtitle:
        update.subtitle = match.subtitle
      case .authors where !match.authors.isEmpty:
        update.authors = match.authors.map {
          BookMetadataUpdate.Person(existingID: authorIDs[$0.lowercased()], name: $0)
        }
      case .narrators where !match.narrators.isEmpty:
        update.narrators = match.narrators
      case .series where !match.series.isEmpty:
        update.series = match.series.map {
          BookMetadataUpdate.Series(existingID: seriesIDs[$0.name.lowercased()], name: $0.name, sequence: $0.sequence)
        }
      case .description:
        update.description = match.description
      case .publisher:
        update.publisher = match.publisher
      case .publishedYear:
        update.publishedYear = match.publishedYear
      case .genres where !match.genres.isEmpty:
        update.genres = match.genres
      case .tags where !match.tags.isEmpty:
        update.tags = match.tags
      case .language:
        update.language = match.language
      case .isbn:
        update.isbn = match.isbn
      case .asin:
        update.asin = match.asin
      case .explicit:
        update.explicit = match.explicit
      case .abridged:
        update.abridged = match.abridged
      case .authors, .narrators, .series, .genres, .tags:
        break
      }
    }
    return update
  }
}

extension String {
  fileprivate var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

extension Array where Element == BookEditView.Entry {
  /// Entries whose name isn't blank.
  fileprivate var nonEmpty: [BookEditView.Entry] {
    filter { !$0.name.trimmed.isEmpty }
  }
}

/// The server stores descriptions as HTML. The Details tab edits them as plain text with line breaks,
/// keeping paragraphs and line breaks when converting back; other markup is dropped only if edited.
enum DescriptionFormat {
  static func plainText(fromHTML html: String) -> String {
    guard html.contains("<") || html.contains("&") else { return html }

    var text = html.replacingOccurrences(of: "\r\n?", with: "\n", options: .regularExpression)
    // Block ends become blank lines and <br> a single line break; the remaining tags are removed.
    text = text.replacingOccurrences(
      of: "</(p|div|h[1-6]|li|blockquote)>",
      with: "\n\n",
      options: [.regularExpression, .caseInsensitive]
    )
    text = text.replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: [.regularExpression, .caseInsensitive])
    text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
    text = decodeEntities(text)

    // Collapse the whitespace HTML ignores, then keep at most one blank line between paragraphs.
    text = text.replacingOccurrences(of: "[ \t]*\n[ \t]*", with: "\n", options: .regularExpression)
    text = text.replacingOccurrences(of: "[ \t]+", with: " ", options: .regularExpression)
    text = text.replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
    return text.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  static func html(fromPlainText text: String) -> String {
    let normalized = text.replacingOccurrences(of: "\r\n?", with: "\n", options: .regularExpression)
    return
      normalized
      .split(separator: #/\n[ \t]*\n/#)
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
      .map { "<p>" + escape($0).replacingOccurrences(of: "\n", with: "<br>") + "</p>" }
      .joined()
  }

  private static func escape(_ text: String) -> String {
    text
      .replacingOccurrences(of: "&", with: "&amp;")
      .replacingOccurrences(of: "<", with: "&lt;")
      .replacingOccurrences(of: ">", with: "&gt;")
  }

  private static func decodeEntities(_ text: String) -> String {
    var text = text.replacing(#/&#(x?)([0-9a-fA-F]+);/#) { match in
      let radix = match.1.isEmpty ? 10 : 16
      guard let code = UInt32(match.2, radix: radix), let scalar = Unicode.Scalar(code) else {
        return String(match.0)
      }
      return String(Character(scalar))
    }
    let entities = [("&nbsp;", " "), ("&quot;", "\""), ("&apos;", "'"), ("&lt;", "<"), ("&gt;", ">"), ("&amp;", "&")]
    for (entity, character) in entities {
      text = text.replacingOccurrences(of: entity, with: character)
    }
    return text
  }
}
