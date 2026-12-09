import API
import SwiftUI

final class RoutesViewModel: RoutesView.Model {
  private let audiobookshelf = Audiobookshelf.shared
  private let server: Server

  init(server: Server) {
    self.server = server
    super.init()
    onAppear()
  }

  override func onAppear() {
    routes = server.routes.map { url in
      Route(url: url, isActive: url == server.activeURL, isSignInURL: url == server.baseURL)
    }
  }

  override func onMove(from source: IndexSet, to destination: Int) {
    var urls = server.routes
    urls.move(fromOffsets: source, toOffset: destination)
    save(urls)
  }

  override func onDelete(at offsets: IndexSet) {
    var urls = server.routes
    urls.remove(atOffsets: offsets)
    save(urls)
  }

  override func onAddRouteTapped() {
    addRoute = AddRouteSheetModel(server: server) { [weak self] url in
      guard let self else { return }
      addRoute = nil
      save(server.routes.insertingRoute(url))
    }
  }

  private func save(_ urls: [URL]) {
    audiobookshelf.authentication.updateRoutes(server.id, routes: urls)
    WatchConnectivityManager.shared.updateContext()
    onAppear()

    Task {
      await server.checkRoutes()
      onAppear()
    }
  }
}
