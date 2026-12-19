import Foundation
import Logging
import Models

@MainActor
final class PlaybackSessionListViewModel: PlaybackSessionListView.Model {
  init() {
    super.init(sessions: [])
  }

  override func onAppear() {
    loadSessions()
  }

  override func onDelete(_ session: PlaybackSession) {
    guard session.id != SessionManager.shared.current?.id else { return }
    sessions.removeAll { $0.id == session.id }
    try? session.delete()
  }

  private func loadSessions() {
    currentSessionID = SessionManager.shared.current?.id
    do {
      sessions = try PlaybackSession.fetchAll()
    } catch {
      AppLogger.viewModel.error("Failed to fetch playback sessions: \(error.localizedDescription)")
      sessions = []
    }
  }
}
