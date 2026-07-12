import API
import Logging
import Models
import Nuke
import SwiftUI

@main
struct AudioBoothTV: App {
  init() {
    AppLogger.bootstrap()
    configureImagePipeline()

    Audiobookshelf.shared.onServerSwitched = { serverID, _ in
      do {
        try ModelContextProvider.shared.switchToServer(serverID)
      } catch {
        AppLogger.general.error("Failed to switch database: \(error.localizedDescription)")
      }
    }

    if let server = Audiobookshelf.shared.authentication.server {
      do {
        try ModelContextProvider.shared.switchToServer(server.id)
      } catch {
        AppLogger.general.error("Failed to initialize database: \(error.localizedDescription)")
      }
    }
  }

  var body: some Scene {
    WindowGroup {
      ContentView()
    }
  }

  static func syncProgress() async {
    do {
      let authorize = try await Audiobookshelf.shared.authentication.authorize()
      for apiProgress in authorize.user.mediaProgress {
        let progress = MediaProgress(from: apiProgress)
        try progress.save()
      }
    } catch {
      AppLogger.general.error("Failed to sync progress: \(error.localizedDescription)")
    }
  }

  private func configureImagePipeline() {
    let config = URLSessionConfiguration.default
    config.timeoutIntervalForResource = 300
    config.timeoutIntervalForRequest = 60

    let dataLoader = DataLoader(configuration: config)
    let pipeline = ImagePipeline(configuration: .init(dataLoader: dataLoader))
    ImagePipeline.shared = pipeline
  }
}
