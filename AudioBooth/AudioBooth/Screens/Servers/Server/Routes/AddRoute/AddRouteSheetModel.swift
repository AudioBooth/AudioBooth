import API
import Foundation

final class AddRouteSheetModel: AddRouteSheet.Model {
  private let server: Server
  private let onAdded: (URL) -> Void
  private var verifyTask: Task<Void, Never>?

  init(server: Server, onAdded: @escaping (URL) -> Void) {
    self.server = server
    self.onAdded = onAdded
    super.init()
  }

  override func onAddTapped() {
    let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
    let fullURL = isTypingScheme ? trimmed : scheme.rawValue + trimmed

    var components = URLComponents(string: fullURL)
    if let port = Int(port) {
      components?.port = port
    }

    guard let url = components?.url, url.host?.isEmpty == false else {
      error = String(localized: "Invalid URL")
      return
    }

    error = nil
    isVerifying = true

    verifyTask = Task {
      do {
        try await Audiobookshelf.shared.authentication.verifyRoute(url, for: server.id)
        guard !Task.isCancelled else { return }
        onAdded(url)
      } catch {
        self.error = error.localizedDescription
      }
      isVerifying = false
    }
  }

  override func onDisappear() {
    verifyTask?.cancel()
  }
}
