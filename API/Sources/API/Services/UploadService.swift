import Foundation

/// Uploads new library items to the server, mirroring the web client's upload page.
///
/// Endpoints used (from the Audiobookshelf server source; `/api/upload` is not in the OpenAPI docs):
/// - `GET /api/libraries/:id` for the library folders and default metadata provider
/// - `GET /api/search/providers`, `GET /api/search/books`, `GET /api/search/podcast` for metadata lookup
/// - `POST /api/filesystem/pathexists` to skip items that already exist
/// - `POST /api/upload` (multipart) to send the files
public final class UploadService {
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

  // MARK: - Library destination

  public func fetchDestination(libraryID: String) async throws -> UploadDestination {
    let networkService = try requireNetworkService()
    let request = NetworkRequest<Data>(path: "/api/libraries/\(libraryID)")
    let data = try await networkService.send(request).value

    // Older servers wrap the library in `{ library: ... }`; newer ones return it directly.
    struct Wrapped: Decodable { let library: UploadDestination }
    let decoder = JSONDecoder()
    if let destination = try? decoder.decode(UploadDestination.self, from: data) {
      return destination
    }
    return try decoder.decode(Wrapped.self, from: data).library
  }

  // MARK: - Metadata

  public func fetchBookProviders() async throws -> [MetadataProvider] {
    struct Response: Decodable {
      struct Providers: Decodable { let books: [MetadataProvider] }
      let providers: Providers
    }

    let networkService = try requireNetworkService()
    let request = NetworkRequest<Response>(path: "/api/search/providers")
    return try await networkService.send(request).value.providers.books
  }

  public func searchBooks(title: String, author: String?, provider: String) async throws -> [MetadataMatch] {
    var query = [
      "provider": provider,
      "fallbackTitleOnly": "1",
      "title": title.trimmingCharacters(in: .whitespacesAndNewlines),
    ]
    if let author = author?.trimmingCharacters(in: .whitespacesAndNewlines), !author.isEmpty {
      query["author"] = author
    }

    let networkService = try requireNetworkService()
    let request = NetworkRequest<[BookResult]>(path: "/api/search/books", query: query, timeout: 60)
    return try await networkService.send(request).value.map(MetadataMatch.init)
  }

  public func searchPodcasts(term: String) async throws -> [MetadataMatch] {
    let networkService = try requireNetworkService()
    let request = NetworkRequest<[PodcastResult]>(
      path: "/api/search/podcast",
      query: ["term": term.trimmingCharacters(in: .whitespacesAndNewlines), "country": "us"],
      timeout: 60
    )
    return try await networkService.send(request).value.map(MetadataMatch.init)
  }

  // MARK: - Upload

  /// Returns the title of the existing item when `directory` is already taken in `folderPath`.
  public func existingItem(directory: String, folderPath: String) async throws -> PathCheck {
    struct Body: Encodable {
      let directory: String
      let folderPath: String
    }
    struct Response: Decodable {
      let exists: Bool
      let libraryItemTitle: String?
    }

    let networkService = try requireNetworkService()
    let request = NetworkRequest<Response>(
      path: "/api/filesystem/pathexists",
      method: .post,
      body: Body(directory: directory, folderPath: folderPath)
    )
    let response = try await networkService.send(request).value
    return PathCheck(exists: response.exists, libraryItemTitle: response.libraryItemTitle)
  }

  /// Uploads one library item. `onProgress` receives a fraction between 0 and 1.
  public func upload(
    _ item: UploadItem,
    libraryID: String,
    folderID: String,
    mediaType: Library.MediaType,
    onProgress: @escaping @Sendable (Double) -> Void
  ) async throws {
    guard !item.files.isEmpty else { throw UploadError.noFiles }

    var fields = [
      ("title", item.title),
      ("library", libraryID),
      ("folder", folderID),
    ]
    if mediaType == .book {
      fields.append(("author", item.author ?? ""))
      fields.append(("series", item.series ?? ""))
    }

    let boundary = "AudioBooth-\(UUID().uuidString)"
    let bodyFile = FileManager.default.temporaryDirectory
      .appendingPathComponent("upload-\(UUID().uuidString).multipart")
    defer { try? FileManager.default.removeItem(at: bodyFile) }

    try await Task.detached(priority: .userInitiated) {
      try MultipartBodyWriter.write(fields: fields, files: item.files, boundary: boundary, to: bodyFile)
    }.value

    let networkService = try requireNetworkService()
    let (data, statusCode) = try await networkService.upload(
      path: "/api/upload",
      bodyFile: bodyFile,
      contentType: "multipart/form-data; boundary=\(boundary)"
    ) { sent, total in
      guard total > 0 else { return }
      onProgress(min(Double(sent) / Double(total), 1))
    }

    guard 200...299 ~= statusCode else {
      throw UploadError.server(statusCode: statusCode, message: UploadError.message(from: data))
    }
    onProgress(1)
  }

  /// Same rules as the server's `sanitizeFilename`, so path checks match the folders it creates.
  public static func sanitizeFilename(_ name: String) -> String {
    var sanitized = name.precomposedStringWithCanonicalMapping
    if let colon = sanitized.firstIndex(of: ":") {
      sanitized.replaceSubrange(colon...colon, with: " - ")
    }

    let illegal = CharacterSet(charactersIn: "/?<>\\:*|\"")
      .union(.newlines)
      .union(CharacterSet(charactersIn: Unicode.Scalar(UInt8(0x00))...Unicode.Scalar(UInt8(0x1F))))
      .union(CharacterSet(charactersIn: Unicode.Scalar(UInt8(0x80))...Unicode.Scalar(UInt8(0x9F))))
    sanitized = String(sanitized.unicodeScalars.filter { !illegal.contains($0) })

    sanitized = sanitized.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
    sanitized = sanitized.replacingOccurrences(of: "[. ]+$", with: "", options: .regularExpression)
    if sanitized.allSatisfy({ $0 == "." }) { return "" }
    return sanitized
  }
}

// MARK: - Public models

public struct UploadDestination: Decodable, Sendable {
  public let id: String
  public let name: String
  public let mediaType: Library.MediaType
  public let provider: String?
  public let folders: [Folder]

  public struct Folder: Decodable, Sendable, Identifiable, Hashable {
    public let id: String
    public let fullPath: String
  }

  enum CodingKeys: String, CodingKey {
    case id, name, mediaType, provider, folders
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decode(String.self, forKey: .id)
    name = try container.decode(String.self, forKey: .name)
    mediaType = (try? container.decode(Library.MediaType.self, forKey: .mediaType)) ?? .book
    provider = try? container.decodeIfPresent(String.self, forKey: .provider)
    folders = (try? container.decodeIfPresent([Folder].self, forKey: .folders)) ?? []
  }
}

public struct MetadataProvider: Decodable, Sendable, Hashable, Identifiable {
  public let value: String
  public let text: String

  public var id: String { value }

  public init(value: String, text: String) {
    self.value = value
    self.text = text
  }
}

/// A metadata search result, normalized across book and podcast providers.
public struct MetadataMatch: Sendable, Identifiable {
  public let id = UUID()
  public let title: String?
  public let subtitle: String?
  public let author: String?
  public let narrator: String?
  public let series: String?
  public let sequence: String?
  public let publishedYear: String?
  public let coverURL: URL?
}

public struct PathCheck: Sendable {
  public let exists: Bool
  public let libraryItemTitle: String?
}

public struct UploadFile: Sendable, Hashable {
  public let url: URL
  public let filename: String
  public let size: Int64

  public init(url: URL, filename: String, size: Int64) {
    self.url = url
    self.filename = filename
    self.size = size
  }
}

public struct UploadItem: Sendable {
  public let title: String
  public let author: String?
  public let series: String?
  public let files: [UploadFile]

  public init(title: String, author: String?, series: String?, files: [UploadFile]) {
    self.title = title
    self.author = author
    self.series = series
    self.files = files
  }
}

public enum UploadError: LocalizedError {
  case noFiles
  case server(statusCode: Int, message: String?)

  public var errorDescription: String? {
    switch self {
    case .noFiles:
      return "There are no files to upload."
    case .server(let statusCode, let message):
      if let message, !message.isEmpty, message != "Forbidden" {
        return message
      }
      if statusCode == 403 {
        return "You don't have permission to upload to this library."
      }
      return "Upload failed with status \(statusCode)."
    }
  }

  /// Mirrors the web client: JSON `{ error }`, plain text, or nothing useful for HTML pages.
  static func message(from data: Data) -> String? {
    guard let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
      !text.isEmpty, !text.hasPrefix("<")
    else { return nil }

    struct ErrorBody: Decodable { let error: String? }
    if let body = try? JSONDecoder().decode(ErrorBody.self, from: data), let error = body.error {
      return error
    }
    return text
  }
}

// MARK: - Private helpers

private struct BookResult: Decodable {
  let title: String?
  let subtitle: String?
  let author: String?
  let narrator: String?
  let publishedYear: String?
  let cover: String?
  let series: [SeriesEntry]?

  struct SeriesEntry: Decodable {
    let series: String?
    let sequence: String?

    enum CodingKeys: String, CodingKey { case series, sequence }

    init(from decoder: Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      series = try? container.decodeIfPresent(String.self, forKey: .series)
      sequence = container.decodeLossyString(forKey: .sequence)
    }
  }

  enum CodingKeys: String, CodingKey {
    case title, subtitle, author, narrator, publishedYear, cover, series
  }

  // Providers are inconsistent (numbers vs strings, string vs array), so decode leniently.
  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    title = container.decodeLossyString(forKey: .title)
    subtitle = container.decodeLossyString(forKey: .subtitle)
    author = container.decodeLossyString(forKey: .author)
    narrator = container.decodeLossyString(forKey: .narrator)
    publishedYear = container.decodeLossyString(forKey: .publishedYear)
    cover = container.decodeLossyString(forKey: .cover)
    series = try? container.decodeIfPresent([SeriesEntry].self, forKey: .series)
  }
}

private struct PodcastResult: Decodable {
  let title: String?
  let artistName: String?
  let cover: String?
}

extension MetadataMatch {
  fileprivate init(_ result: BookResult) {
    let firstSeries = result.series?.first(where: { !($0.series ?? "").isEmpty })
    self.init(
      title: result.title,
      subtitle: result.subtitle,
      author: result.author,
      narrator: result.narrator,
      series: firstSeries?.series,
      sequence: firstSeries?.sequence,
      publishedYear: result.publishedYear,
      coverURL: result.cover.flatMap(URL.init(string:))
    )
  }

  fileprivate init(_ result: PodcastResult) {
    self.init(
      title: result.title,
      subtitle: nil,
      author: result.artistName,
      narrator: nil,
      series: nil,
      sequence: nil,
      publishedYear: nil,
      coverURL: result.cover.flatMap(URL.init(string:))
    )
  }
}

extension KeyedDecodingContainer {
  fileprivate func decodeLossyString(forKey key: Key) -> String? {
    if let value = try? decodeIfPresent(String.self, forKey: key) { return value }
    if let value = try? decodeIfPresent(Double.self, forKey: key) {
      return value.rounded() == value ? String(Int(value)) : String(value)
    }
    if let values = try? decodeIfPresent([String].self, forKey: key) {
      return values.joined(separator: ", ")
    }
    return nil
  }
}

/// Writes a multipart/form-data body to disk, streaming file contents in chunks
/// so large audiobooks never have to fit in memory.
private enum MultipartBodyWriter {
  static func write(fields: [(String, String)], files: [UploadFile], boundary: String, to destination: URL) throws {
    FileManager.default.createFile(atPath: destination.path, contents: nil)
    let output = try FileHandle(forWritingTo: destination)
    defer { try? output.close() }

    func append(_ string: String) throws {
      try output.write(contentsOf: Data(string.utf8))
    }

    for (name, value) in fields {
      try append("--\(boundary)\r\n")
      try append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n")
      try append("\(value)\r\n")
    }

    // The server collects every file regardless of field name; the web client uses "0", "1", …
    for (index, file) in files.enumerated() {
      let filename = file.filename
        .replacingOccurrences(of: "\"", with: "%22")
        .replacingOccurrences(of: "\r", with: "")
        .replacingOccurrences(of: "\n", with: "")

      try append("--\(boundary)\r\n")
      try append("Content-Disposition: form-data; name=\"\(index)\"; filename=\"\(filename)\"\r\n")
      try append("Content-Type: application/octet-stream\r\n\r\n")

      let accessing = file.url.startAccessingSecurityScopedResource()
      defer { if accessing { file.url.stopAccessingSecurityScopedResource() } }

      let input = try FileHandle(forReadingFrom: file.url)
      defer { try? input.close() }
      while let chunk = try input.read(upToCount: 4 * 1024 * 1024), !chunk.isEmpty {
        try output.write(contentsOf: chunk)
      }
      try append("\r\n")
    }

    try append("--\(boundary)--\r\n")
  }
}
