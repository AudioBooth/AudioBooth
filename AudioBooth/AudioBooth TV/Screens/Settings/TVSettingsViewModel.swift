import API
import Combine
import Foundation
import Nuke

final class TVSettingsViewModel: TVSettingsView.Model {
  private let audiobookshelf = Audiobookshelf.shared

  override func onAppear() {
    currentLibraryID = audiobookshelf.libraries.current?.id
    Task {
      do {
        let fetched = try await audiobookshelf.libraries.fetch()
        libraries = fetched.filter { $0.mediaType == .book }
      } catch {
        libraries = audiobookshelf.libraries.libraries.filter { $0.mediaType == .book }
      }
    }
    Task { await refreshCacheSize() }
  }

  override func onLibrarySelected(_ library: Library) {
    guard library.id != currentLibraryID else { return }
    audiobookshelf.libraries.current = library
    currentLibraryID = library.id
  }

  override func onLogoutTapped() {
    guard let serverID = audiobookshelf.authentication.server?.id else { return }
    audiobookshelf.logout(serverID: serverID)
  }

  override func onClearCacheTapped() {
    showClearCacheConfirmation = true
  }

  override func onConfirmClearCache() {
    Task {
      isClearingCache = true
      ImagePipeline.shared.cache.removeAll()
      if let dataCache = ImagePipeline.shared.configuration.dataCache as? DataCache {
        dataCache.removeAll()
        dataCache.flush()
      }
      URLCache.shared.removeAllCachedResponses()
      try? await Task.sleep(for: .seconds(0.3))
      await refreshCacheSize()
      isClearingCache = false
    }
  }

  private func refreshCacheSize() async {
    let bytes: Int64
    if let dataCache = ImagePipeline.shared.configuration.dataCache as? DataCache {
      bytes = await Task.detached { Int64(dataCache.totalSize) }.value
    } else {
      bytes = 0
    }
    cacheSize = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
  }
}
