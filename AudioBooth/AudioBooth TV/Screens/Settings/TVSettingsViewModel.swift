import API
import Combine
import Foundation
import Logging
import Nuke

final class TVSettingsViewModel: TVSettingsView.Model {
  private let audiobookshelf = Audiobookshelf.shared

  override func onAppear() {
    currentLibraryID = audiobookshelf.libraries.current?.id
    refreshServers()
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

  override func onServerSelected(_ server: ServerItem) {
    selectedServer = server
    showConnectionActions = true
  }

  override func onSwitchConnection() {
    guard let server = selectedServer, server.id != currentServerID else { return }
    Task {
      do {
        await TVPlayerManager.shared.stopAndCloseSession()
        try await audiobookshelf.switchToServer(server.id)
        currentServerID = server.id

        if audiobookshelf.libraries.current == nil {
          let fetched = try? await audiobookshelf.libraries.fetch()
          if let library = fetched?.first(where: { $0.mediaType == .book }) {
            audiobookshelf.libraries.current = library
          }
        }

        audiobookshelf.libraries.objectWillChange.send()
      } catch {
        AppLogger.general.error("Failed to switch server: \(error.localizedDescription)")
      }
    }
  }

  override func onLogoutConnection() {
    guard let server = selectedServer else { return }
    let wasActive = server.id == currentServerID

    Task {
      if wasActive {
        await TVPlayerManager.shared.stopAndCloseSession()
        TVTopShelfManager.shared.clear()
      }
      audiobookshelf.logout(serverID: server.id)

      guard wasActive, let nextServer = audiobookshelf.authentication.servers.values.first else {
        refreshServers()
        return
      }

      try? await audiobookshelf.switchToServer(nextServer.id)

      if audiobookshelf.libraries.current == nil,
        let fetched = try? await audiobookshelf.libraries.fetch(),
        let library = fetched.first(where: { $0.mediaType == .book })
      {
        audiobookshelf.libraries.current = library
      }

      audiobookshelf.libraries.objectWillChange.send()
      refreshServers()
    }
  }

  override func onAddConnectionTapped() {
    let loginModel = TVLoginViewModel()
    loginModel.onComplete = { [weak self] in
      self?.showAddConnection = false
    }
    addConnectionModel = loginModel
    showAddConnection = true
  }

  override func onAddConnectionDismissed() {
    addConnectionModel = nil

    if audiobookshelf.authentication.isAuthenticated, audiobookshelf.libraries.current == nil,
      let library = audiobookshelf.libraries.libraries.first(where: { $0.mediaType == .book })
    {
      audiobookshelf.libraries.current = library
    }

    onAppear()
  }

  private func refreshServers() {
    servers = audiobookshelf.authentication.servers.values
      .map { server in
        ServerItem(
          id: server.id,
          name: server.alias ?? server.baseURL.host() ?? "Unknown Server",
          username: server.username
        )
      }
      .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    currentServerID = audiobookshelf.authentication.server?.id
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
