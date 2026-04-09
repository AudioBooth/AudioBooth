import API
import Combine
import Foundation
import Models

final class TVLoginViewModel: TVLoginView.Model {
  private let audiobookshelf = Audiobookshelf.shared

  override func onLoginTapped() {
    guard !serverURL.isEmpty, !username.isEmpty else { return }

    var url = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
    if !url.hasPrefix("http://") && !url.hasPrefix("https://") {
      url = "http://\(url)"
    }

    isLoading = true
    error = nil

    Task {
      do {
        let serverID = try await audiobookshelf.authentication.login(
          serverURL: url,
          username: username,
          password: password
        )
        try await audiobookshelf.switchToServer(serverID)
        let libraries = try await audiobookshelf.libraries.fetch()
        let bookLibraries = libraries.filter { $0.mediaType == .book }

        if bookLibraries.count == 1, let library = bookLibraries.first {
          selectLibrary(library)
        } else {
          self.libraries = bookLibraries
          showLibraryPicker = true
        }
      } catch {
        self.error = error.localizedDescription
      }

      isLoading = false
    }
  }

  override func onLibrarySelected(_ library: Library) {
    selectLibrary(library)
  }

  private func selectLibrary(_ library: Library) {
    audiobookshelf.libraries.current = library
  }
}
