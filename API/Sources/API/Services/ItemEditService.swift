import Foundation

/// Edits a book's metadata and cover, mirroring the web client's item edit modal
/// (the "Details", "Cover" and "Match" tabs).
///
/// Endpoints used (from the Audiobookshelf server source):
/// - `PATCH /api/items/:id/media` to update metadata and tags
/// - `POST /api/items/:id/cover` with JSON `{ url }` or a multipart `cover` file
/// - `PATCH /api/items/:id/cover` with `{ cover: path }` to use an image already in the item folder
/// - `DELETE /api/items/:id/cover` to remove the cover
/// - `GET /api/search/providers`, `GET /api/search/covers`, `GET /api/search/books`
public final class ItemEditService {
  private let audiobookshelf: Audiobookshelf

  init(audiobookshelf: Audiobookshelf) {
    self.audiobookshelf = audiobookshelf
  }

  private func requireNetworkService() throws -> NetworkService {
    guard let networkService = audiobookshelf.networkService else {
      throw Audiobookshelf.AudiobookshelfError.networkError(
        "Network service not configured. Please login first."
      )
    }
    return networkService
  }

  // MARK: - Details

  /// Sends only the fields that are set in `update`.
  public func updateMetadata(itemID: String, update: BookMetadataUpdate) async throws {
    let networkService = try requireNetworkService()
    let request = NetworkRequest<Data>(
      path: "/api/items/\(itemID)/media",
      method: .patch,
      body: update,
      timeout: 60
    )
    _ = try await networkService.send(request)
  }

  // MARK: - Providers

  /// Metadata and cover providers offered by the server.
  public func fetchProviders() async throws -> EditProviders {
    struct Response: Decodable {
      struct Providers: Decodable {
        let books: [SearchProvider]?
        let booksCovers: [SearchProvider]?
      }
      let providers: Providers
    }

    let networkService = try requireNetworkService()
    let request = NetworkRequest<Response>(path: "/api/search/providers")
    let providers = try await networkService.send(request).value.providers
    return EditProviders(
      books: providers.books ?? EditProviders.fallback.books,
      covers: providers.booksCovers ?? EditProviders.fallback.covers
    )
  }

  // MARK: - Cover

  public func searchCovers(title: String, author: String?, provider: String) async throws -> [URL] {
    struct Response: Decodable { let results: [String]? }

    var query = [
      "provider": provider,
      "title": title.trimmingCharacters(in: .whitespacesAndNewlines),
    ]
    if let author = author?.trimmingCharacters(in: .whitespacesAndNewlines), !author.isEmpty {
      query["author"] = author
    }

    let networkService = try requireNetworkService()
    let request = NetworkRequest<Response>(path: "/api/search/covers", query: query, timeout: 60)
    let results = try await networkService.send(request).value.results ?? []

    // Some providers return duplicates; keep the first occurrence.
    var seen = Set<String>()
    return results.filter { seen.insert($0).inserted }.compactMap(URL.init(string:))
  }

  /// Asks the server to download the image at `url` and use it as the cover.
  public func setCover(itemID: String, from url: URL) async throws {
    struct Body: Encodable { let url: String }

    let networkService = try requireNetworkService()
    let request = NetworkRequest<Data>(
      path: "/api/items/\(itemID)/cover",
      method: .post,
      body: Body(url: url.absoluteString),
      timeout: 60
    )
    _ = try await networkService.send(request)
  }

  /// Uses an image file that already exists in the item's folder on the server.
  public func setCover(itemID: String, serverPath: String) async throws {
    struct Body: Encodable { let cover: String }

    let networkService = try requireNetworkService()
    let request = NetworkRequest<Data>(
      path: "/api/items/\(itemID)/cover",
      method: .patch,
      body: Body(cover: serverPath)
    )
    _ = try await networkService.send(request)
  }

  /// Uploads image data as the new cover.
  public func uploadCover(itemID: String, imageData: Data, filename: String, mimeType: String) async throws {
    let boundary = "AudioBooth-\(UUID().uuidString)"
    let safeFilename =
      filename
      .replacingOccurrences(of: "\"", with: "%22")
      .replacingOccurrences(of: "\r", with: "")
      .replacingOccurrences(of: "\n", with: "")

    var body = Data()
    body.append(Data("--\(boundary)\r\n".utf8))
    body.append(Data("Content-Disposition: form-data; name=\"cover\"; filename=\"\(safeFilename)\"\r\n".utf8))
    body.append(Data("Content-Type: \(mimeType)\r\n\r\n".utf8))
    body.append(imageData)
    body.append(Data("\r\n--\(boundary)--\r\n".utf8))

    let bodyFile = FileManager.default.temporaryDirectory
      .appendingPathComponent("cover-\(UUID().uuidString).multipart")
    try body.write(to: bodyFile)
    defer { try? FileManager.default.removeItem(at: bodyFile) }

    let networkService = try requireNetworkService()
    let (data, statusCode) = try await networkService.upload(
      path: "/api/items/\(itemID)/cover",
      bodyFile: bodyFile,
      contentType: "multipart/form-data; boundary=\(boundary)",
      onProgress: { _, _ in }
    )

    guard 200...299 ~= statusCode else {
      let message = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
      throw NetworkError.httpError(statusCode: statusCode, message: message)
    }
  }

  public func removeCover(itemID: String) async throws {
    let networkService = try requireNetworkService()
    let request = NetworkRequest<Data>(path: "/api/items/\(itemID)/cover", method: .delete)
    _ = try await networkService.send(request)
  }

  // MARK: - Match

  public func searchMatches(
    itemID: String,
    title: String,
    author: String?,
    provider: String
  ) async throws -> [BookMatch] {
    var query = [
      "id": itemID,
      "provider": provider,
      "fallbackTitleOnly": "1",
      "title": title.trimmingCharacters(in: .whitespacesAndNewlines),
    ]
    if let author = author?.trimmingCharacters(in: .whitespacesAndNewlines), !author.isEmpty {
      query["author"] = author
    }

    let networkService = try requireNetworkService()
    let request = NetworkRequest<[BookMatch]>(path: "/api/search/books", query: query, timeout: 60)
    return try await networkService.send(request).value
  }
}

extension Audiobookshelf {
  /// Metadata and cover editing for library items.
  public var itemEdit: ItemEditService { ItemEditService(audiobookshelf: self) }
}

// MARK: - Models

public struct EditProviders: Sendable {
  public let books: [SearchProvider]
  public let covers: [SearchProvider]

  /// Used when the server is too old to expose `/api/search/providers`.
  public static let fallback = EditProviders(
    books: [
      SearchProvider(value: "google", text: "Google Books"),
      SearchProvider(value: "openlibrary", text: "Open Library"),
      SearchProvider(value: "itunes", text: "iTunes"),
      SearchProvider(value: "audible", text: "Audible.com"),
      SearchProvider(value: "audible.uk", text: "Audible.co.uk"),
      SearchProvider(value: "audible.de", text: "Audible.de"),
      SearchProvider(value: "audible.fr", text: "Audible.fr"),
      SearchProvider(value: "audible.es", text: "Audible.es"),
      SearchProvider(value: "fantlab", text: "FantLab.ru"),
    ],
    covers: [
      SearchProvider(value: "best", text: "Best"),
      SearchProvider(value: "all", text: "All"),
      SearchProvider(value: "google", text: "Google Books"),
      SearchProvider(value: "openlibrary", text: "Open Library"),
      SearchProvider(value: "itunes", text: "iTunes"),
      SearchProvider(value: "audible", text: "Audible.com"),
      SearchProvider(value: "fantlab", text: "FantLab.ru"),
      SearchProvider(value: "audiobookcovers", text: "AudiobookCovers.com"),
    ]
  )

  public init(books: [SearchProvider], covers: [SearchProvider]) {
    self.books = books
    self.covers = covers
  }
}

/// Fields to send to `PATCH /api/items/:id/media`. `nil` fields are left untouched on the server.
public struct BookMetadataUpdate: Encodable, Sendable {
  public struct Person: Encodable, Sendable {
    public let id: String
    public let name: String

    /// `existingID` should be the server ID for known entries; new entries get a `new-` ID
    /// so the server looks them up by name or creates them, like the web client does.
    public init(existingID: String?, name: String) {
      self.id = existingID ?? "new-\(UUID().uuidString)"
      self.name = name
    }
  }

  public struct Series: Encodable, Sendable {
    public let id: String
    public let name: String
    public let sequence: String?

    public init(existingID: String?, name: String, sequence: String?) {
      self.id = existingID ?? "new-\(UUID().uuidString)"
      self.name = name
      self.sequence = sequence
    }
  }

  public var title: String?
  public var subtitle: String?
  public var authors: [Person]?
  public var narrators: [String]?
  public var series: [Series]?
  public var genres: [String]?
  public var publishedYear: String?
  public var publisher: String?
  public var description: String?
  public var isbn: String?
  public var asin: String?
  public var language: String?
  public var explicit: Bool?
  public var abridged: Bool?
  public var tags: [String]?

  public init() {}

  public var isEmpty: Bool {
    title == nil && subtitle == nil && authors == nil && narrators == nil && series == nil
      && genres == nil && publishedYear == nil && publisher == nil && description == nil
      && isbn == nil && asin == nil && language == nil && explicit == nil && abridged == nil
      && tags == nil
  }

  private enum RootKeys: String, CodingKey { case metadata, tags }

  private enum MetadataKeys: String, CodingKey {
    case title, subtitle, authors, narrators, series, genres, publishedYear, publisher
    case description, isbn, asin, language, explicit, abridged
  }

  public func encode(to encoder: Encoder) throws {
    var root = encoder.container(keyedBy: RootKeys.self)
    var metadata = root.nestedContainer(keyedBy: MetadataKeys.self, forKey: .metadata)
    try metadata.encodeIfPresent(title, forKey: .title)
    try metadata.encodeIfPresent(subtitle, forKey: .subtitle)
    try metadata.encodeIfPresent(authors, forKey: .authors)
    try metadata.encodeIfPresent(narrators, forKey: .narrators)
    try metadata.encodeIfPresent(series, forKey: .series)
    try metadata.encodeIfPresent(genres, forKey: .genres)
    try metadata.encodeIfPresent(publishedYear, forKey: .publishedYear)
    try metadata.encodeIfPresent(publisher, forKey: .publisher)
    try metadata.encodeIfPresent(description, forKey: .description)
    try metadata.encodeIfPresent(isbn, forKey: .isbn)
    try metadata.encodeIfPresent(asin, forKey: .asin)
    try metadata.encodeIfPresent(language, forKey: .language)
    try metadata.encodeIfPresent(explicit, forKey: .explicit)
    try metadata.encodeIfPresent(abridged, forKey: .abridged)
    try root.encodeIfPresent(tags, forKey: .tags)
  }
}

/// A full metadata search result from `/api/search/books`.
public struct BookMatch: Decodable, Sendable, Identifiable {
  public struct SeriesEntry: Sendable, Hashable {
    public let name: String
    public let sequence: String?
  }

  public let id = UUID()
  public let title: String?
  public let subtitle: String?
  public let authors: [String]
  public let narrators: [String]
  public let series: [SeriesEntry]
  public let publisher: String?
  public let publishedYear: String?
  public let description: String?
  public let coverURL: URL?
  public let isbn: String?
  public let asin: String?
  public let genres: [String]
  public let tags: [String]
  public let language: String?
  public let explicit: Bool?
  public let abridged: Bool?

  enum CodingKeys: String, CodingKey {
    case title, subtitle, author, narrator, series, publisher, publishedYear, description
    case cover, isbn, asin, genres, tags, language, explicit, abridged
  }

  private struct RawSeries: Decodable {
    let series: String?
    let sequence: String?

    enum CodingKeys: String, CodingKey { case series, sequence }

    init(from decoder: Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      series = container.lossyString(forKey: .series)
      sequence = container.lossyString(forKey: .sequence)
    }
  }

  // Providers are inconsistent (numbers vs strings, string vs array), so decode leniently.
  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    title = container.lossyString(forKey: .title)
    subtitle = container.lossyString(forKey: .subtitle)
    authors = container.lossyList(forKey: .author)
    narrators = container.lossyList(forKey: .narrator)
    publisher = container.lossyString(forKey: .publisher)
    publishedYear = container.lossyString(forKey: .publishedYear)
    description = container.lossyString(forKey: .description)
    coverURL = container.lossyString(forKey: .cover).flatMap(URL.init(string:))
    isbn = container.lossyString(forKey: .isbn)
    asin = container.lossyString(forKey: .asin)
    genres = container.lossyList(forKey: .genres)
    tags = container.lossyList(forKey: .tags)
    language = container.lossyString(forKey: .language)
    explicit = try? container.decodeIfPresent(Bool.self, forKey: .explicit)
    abridged = try? container.decodeIfPresent(Bool.self, forKey: .abridged)

    let rawSeries = (try? container.decodeIfPresent([RawSeries].self, forKey: .series)) ?? []
    series = rawSeries.compactMap { entry in
      guard let name = entry.series?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { return nil }
      return SeriesEntry(name: name, sequence: entry.sequence)
    }
  }
}

extension KeyedDecodingContainer {
  fileprivate func lossyString(forKey key: Key) -> String? {
    let value: String?
    if let string = try? decodeIfPresent(String.self, forKey: key) {
      value = string
    } else if let number = try? decodeIfPresent(Double.self, forKey: key) {
      value = number.rounded() == number ? String(Int(number)) : String(number)
    } else if let strings = try? decodeIfPresent([String].self, forKey: key) {
      value = strings.joined(separator: ", ")
    } else {
      value = nil
    }
    guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
      return nil
    }
    return trimmed
  }

  /// Accepts either an array or a comma-separated string.
  fileprivate func lossyList(forKey key: Key) -> [String] {
    let raw: [String]
    if let strings = try? decodeIfPresent([String].self, forKey: key) {
      raw = strings
    } else if let string = try? decodeIfPresent(String.self, forKey: key) {
      raw = string.components(separatedBy: ",")
    } else {
      raw = []
    }
    return raw.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
  }
}

/// A metadata or cover provider as listed by `/api/search/providers`.
public struct SearchProvider: Decodable, Sendable, Hashable, Identifiable {
  public let value: String
  public let text: String

  public var id: String { value }

  public init(value: String, text: String) {
    self.value = value
    self.text = text
  }
}
