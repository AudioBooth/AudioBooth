import API
import Foundation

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
}
