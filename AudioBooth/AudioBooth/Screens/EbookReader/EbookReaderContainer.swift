import Combine
import SwiftUI

struct EbookReaderContainer: View {
  @State var model: EbookReaderView.Model

  @ObservedObject private var playerManager = PlayerManager.shared

  var body: some View {
    NavigationStack {
      EbookReaderView(model: model)
        .id(model.id)
    }
    .onAppear {
      UIApplication.shared.isIdleTimerDisabled = UserPreferences.shared.keepScreenAwakeInPlayer
      playerManager.openReader = model
    }
    .onDisappear {
      UIApplication.shared.isIdleTimerDisabled = false
      playerManager.openReader = nil
    }
    .onChange(of: playerManager.openReader?.id) {
      model = playerManager.openReader ?? model
    }
  }
}
