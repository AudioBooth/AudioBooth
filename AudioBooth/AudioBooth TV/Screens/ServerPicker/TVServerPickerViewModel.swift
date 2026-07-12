import API
import Combine
import Foundation

final class TVServerPickerViewModel: TVServerPickerView.Model {
  private let audiobookshelf = Audiobookshelf.shared

  init() {
    super.init(servers: Self.serverItems())
  }

  private static func serverItems() -> [ServerItem] {
    Audiobookshelf.shared.authentication.servers.values
      .map { server in
        ServerItem(
          id: server.id,
          name: server.alias ?? server.baseURL.host() ?? "Unknown Server",
          username: server.username
        )
      }
      .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
  }

  override func onServerSelected(_ server: ServerItem) {
    guard !isLoading else { return }

    isLoading = true
    error = nil

    Task {
      do {
        try await audiobookshelf.switchToServer(server.id)

        if audiobookshelf.libraries.current != nil {
          onComplete?()
        } else {
          let fetched = try await audiobookshelf.libraries.fetch()
          let bookLibraries = fetched.filter { $0.mediaType == .book }

          if bookLibraries.count == 1, let library = bookLibraries.first {
            audiobookshelf.libraries.current = library
            onComplete?()
          } else {
            libraries = bookLibraries
            showLibraryPicker = true
          }
        }
      } catch {
        self.error = error.localizedDescription
      }

      isLoading = false
    }
  }

  override func onLibrarySelected(_ library: Library) {
    audiobookshelf.libraries.current = library
    onComplete?()
  }
}
