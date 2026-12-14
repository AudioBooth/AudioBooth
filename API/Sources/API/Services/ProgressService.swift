import Foundation

public final class ProgressService: Sendable {
  private let audiobookshelf: Audiobookshelf

  init(audiobookshelf: Audiobookshelf) {
    self.audiobookshelf = audiobookshelf
  }

  public func fetch(
    bookID: String,
    timeout: TimeInterval? = nil
  ) async throws -> User.MediaProgress? {
    let request = NetworkRequest<User.MediaProgress>(
      path: "/api/me/progress/\(bookID)",
      method: .get,
      timeout: timeout
    )

    do {
      return try await send(request)
    } catch NetworkError.httpError(statusCode: 404, _) {
      return nil
    } catch {
      throw Audiobookshelf.AudiobookshelfError.networkError(
        "Failed to fetch media progress: \(error.localizedDescription)"
      )
    }
  }

  public func update(
    bookID: String,
    currentTime: TimeInterval? = nil,
    duration: TimeInterval? = nil,
    ebookProgress: Double? = nil,
    ebookLocation: String? = nil,
    isFinished: Bool? = nil
  ) async throws {
    var progress: Double?
    if let currentTime, let duration, duration > 0 {
      progress = min(1, max(0, currentTime / duration))
    }

    let request = NetworkRequest<Data>(
      path: "/api/me/progress/\(bookID)",
      method: .patch,
      body: ProgressUpdate(
        currentTime: currentTime,
        duration: duration,
        progress: progress,
        ebookProgress: ebookProgress,
        ebookLocation: ebookLocation,
        isFinished: isFinished ?? progress.map { $0 >= 1 }
      )
    )

    _ = try await send(request, failure: "Failed to update book progress")
  }

  public func markAsFinished(bookID: String) async throws {
    try await update(bookID: bookID, isFinished: true)
  }

  public func reset(progressID: String) async throws {
    let request = NetworkRequest<Data>(
      path: "/api/me/progress/\(progressID)",
      method: .delete
    )

    _ = try await send(request, failure: "Failed to reset book progress")
  }

  public func removeFromContinueListening(_ progressID: String) async throws {
    struct Response: Codable {}

    let request = NetworkRequest<Response>(
      path: "/api/me/progress/\(progressID)/remove-from-continue-listening",
      method: .get
    )

    _ = try await send(request, failure: "Failed to remove from continue listening")
  }

  private struct ProgressUpdate: Encodable {
    let currentTime: TimeInterval?
    let duration: TimeInterval?
    let progress: Double?
    let ebookProgress: Double?
    let ebookLocation: String?
    let isFinished: Bool?
  }

  private func send<T: Decodable>(_ request: NetworkRequest<T>, failure: String) async throws -> T {
    do {
      return try await send(request)
    } catch {
      throw Audiobookshelf.AudiobookshelfError.networkError(
        "\(failure): \(error.localizedDescription)"
      )
    }
  }

  private func send<T: Decodable>(_ request: NetworkRequest<T>) async throws -> T {
    guard let networkService = audiobookshelf.networkService else {
      throw Audiobookshelf.AudiobookshelfError.networkError(
        "Network service not configured. Please login first."
      )
    }

    return try await networkService.send(request).value
  }
}
