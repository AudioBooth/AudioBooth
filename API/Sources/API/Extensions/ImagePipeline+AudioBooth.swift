import Foundation
import Nuke

extension ImagePipeline {
  nonisolated(unsafe) public static var coverFile: (@Sendable (_ serverID: String, _ itemID: String) -> URL)?

  nonisolated private static let dataCache = try? DataCache(name: "me.jgrenier.audioBS.images")

  @MainActor static func audioBooth(server: Server?) -> ImagePipeline {
    ImagePipeline(delegate: AudioBoothPipelineDelegate(serverID: server?.id)) {
      let configuration = DataLoader.defaultConfiguration
      configuration.urlCache = nil
      configuration.httpAdditionalHeaders = server?.customHeaders
      $0.dataLoader = DataLoader(configuration: configuration)

      $0.dataCache = dataCache
    }
  }
}

private final class AudioBoothPipelineDelegate: ImagePipeline.Delegate {
  private let serverID: String?

  init(serverID: String?) {
    self.serverID = serverID
  }

  func cacheKey(for request: ImageRequest, pipeline: ImagePipeline) -> String? {
    guard request.thumbnail == nil,
      let absolute = request.url?.absoluteString,
      let range = absolute.range(of: "/api/")
    else { return nil }
    return String(absolute[range.lowerBound...]) + ImageProcessors.Composition(request.processors).identifier
  }

  func dataCache(for request: ImageRequest, pipeline: ImagePipeline) -> (any DataCaching)? {
    savedCover(for: request) == nil ? pipeline.configuration.dataCache : nil
  }

  func dataLoader(for request: ImageRequest, pipeline: ImagePipeline) -> any DataLoading {
    guard request.urlRequest?.cachePolicy != .reloadIgnoringLocalCacheData, let file = savedCover(for: request) else {
      return pipeline.configuration.dataLoader
    }
    return SavedCoverLoader(file: file, loader: pipeline.configuration.dataLoader)
  }

  private func savedCover(for request: ImageRequest) -> URL? {
    guard let serverID,
      let url = request.url,
      url.lastPathComponent == "cover",
      url.path().contains("/api/items/"),
      let file = ImagePipeline.coverFile?(serverID, url.deletingLastPathComponent().lastPathComponent),
      FileManager.default.fileExists(atPath: file.path)
    else { return nil }
    return file
  }
}

private struct SavedCoverLoader: DataLoading {
  let file: URL
  let loader: any DataLoading

  func loadData(
    with request: URLRequest,
    didReceiveData: @escaping @Sendable (Data, URLResponse) -> Void,
    completion: @escaping @Sendable (Error?) -> Void
  ) -> any Cancellable {
    loader.loadData(with: URLRequest(url: file), didReceiveData: didReceiveData, completion: completion)
  }
}
