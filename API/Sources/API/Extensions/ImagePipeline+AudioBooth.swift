import Foundation
import Nuke

extension ImagePipeline {
  nonisolated private static let dataCache = try? DataCache(name: "me.jgrenier.audioBS.images")

  nonisolated static func audioBooth(customHeaders: [String: String]?) -> ImagePipeline {
    ImagePipeline(delegate: RouteCacheKeyDelegate()) {
      let configuration = DataLoader.defaultConfiguration
      configuration.urlCache = nil
      configuration.httpAdditionalHeaders = customHeaders
      $0.dataLoader = DataLoader(configuration: configuration)

      $0.dataCache = dataCache
    }
  }
}

private final class RouteCacheKeyDelegate: ImagePipeline.Delegate {
  func cacheKey(for request: ImageRequest, pipeline: ImagePipeline) -> String? {
    guard request.thumbnail == nil,
      let absolute = request.url?.absoluteString,
      let range = absolute.range(of: "/api/")
    else { return nil }
    return String(absolute[range.lowerBound...]) + ImageProcessors.Composition(request.processors).identifier
  }
}
