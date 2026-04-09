import Combine
import Foundation

final class TVPlayerManager: ObservableObject {
  static let shared = TVPlayerManager()

  @Published var current: TVPlayerView.Model?
  @Published var isShowingPlayer = false
  @Published var bookIDForDetails: String?
  var scrollToCurrentChapter = false

  private init() {}

  func play(_ model: TVPlayerView.Model) {
    current?.onStop()
    current = model
    isShowingPlayer = true
  }

  func dismissPlayer() {
    isShowingPlayer = false
  }

  func stop() {
    current?.onStop()
    isShowingPlayer = false
    current = nil
  }
}
