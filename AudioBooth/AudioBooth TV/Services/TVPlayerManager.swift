import API
import Combine
import Foundation

final class TVPlayerManager: ObservableObject {
  static let shared = TVPlayerManager()

  @Published var current: TVPlayerView.Model?
  @Published var isShowingPlayer = false

  private init() {}

  func play(_ model: TVPlayerView.Model) {
    current?.onStop()
    current = model
    isShowingPlayer = true
  }

  func play(bookID: String) async {
    if current?.id == bookID {
      isShowingPlayer = true
      return
    }
    guard let book = try? await Audiobookshelf.shared.books.fetch(id: bookID) else { return }
    play(TVPlayerViewModel(book: book))
  }

  func dismissPlayer() {
    isShowingPlayer = false
  }

  func stop() {
    current?.onStop()
    isShowingPlayer = false
    current = nil
  }

  func stopAndCloseSession() async {
    stop()
    await TVSessionManager.shared.closeSession()
  }
}
