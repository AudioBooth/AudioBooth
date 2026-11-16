import API
import Combine
import Foundation
import Models

final class TVLoginViewModel: TVLoginView.Model {
  private let audiobookshelf = Audiobookshelf.shared
  private let existingServerID: String?

  init(existingServerID: String? = nil) {
    self.existingServerID = existingServerID

    super.init()

    guard let existingServerID, let server = audiobookshelf.authentication.servers[existingServerID] else {
      return
    }

    serverURL = server.baseURL.absoluteString
    username = server.username ?? ""
  }

  override func onLoginTapped() {
    guard !serverURL.isEmpty, !username.isEmpty else { return }

    var url = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
    if !url.hasPrefix("http://"), !url.hasPrefix("https://") {
      url = "http://\(url)"
    }

    isLoading = true
    error = nil

    Task {
      do {
        let serverID = try await audiobookshelf.authentication.login(
          serverURL: url,
          username: username,
          password: password,
          existingServerID: existingServerID
        )
        if serverID != audiobookshelf.authentication.server?.id {
          await TVPlayerManager.shared.stopAndCloseSession()
        }
        try await audiobookshelf.switchToServer(serverID)

        if audiobookshelf.libraries.current != nil {
          onComplete?()
        } else {
          let libraries = try await audiobookshelf.libraries.fetch()
          let bookLibraries = libraries.filter { $0.mediaType == .book }

          if bookLibraries.count == 1, let library = bookLibraries.first {
            audiobookshelf.libraries.current = library
            onComplete?()
          } else {
            self.libraries = bookLibraries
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
