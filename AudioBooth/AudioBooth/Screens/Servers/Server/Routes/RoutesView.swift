import API
import Combine
import SwiftUI

struct RoutesView: View {
  @Environment(\.appTheme) var theme
  @StateObject var model: Model

  var body: some View {
    List {
      Section {
        ForEach(model.routes) { route in
          row(route)
            .deleteDisabled(route.isSignInURL)
        }
        .onMove(perform: model.onMove)
        .onDelete(perform: model.onDelete)

        Button("Add Route", systemImage: "plus", action: model.onAddRouteTapped)
      } footer: {
        Text(
          "Routes are listed in order of preference. The first one that responds is used, so the app switches automatically between your local network and remote addresses."
        )
      }
      .listRowBackground(theme.colors.background.card)
    }
    .scrollContentBackground(.hidden)
    .background(theme.colors.background.page.ignoresSafeArea())
    .navigationTitle("Routes")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      EditButton()
    }
    .sheet(item: $model.addRoute) { addRoute in
      AddRouteSheet(model: addRoute)
    }
    .onAppear(perform: model.onAppear)
  }

  private func row(_ route: Model.Route) -> some View {
    Label {
      VStack(alignment: .leading, spacing: 2) {
        HStack {
          kindLabel(route)
            .font(.headline)

          if route.isActive {
            Chip(title: String(localized: "In use"), color: .green)
          }
        }

        Text(verbatim: route.url.absoluteString)
          .font(.caption)
          .foregroundStyle(.secondary)
      }
    } icon: {
      Image(systemName: kindIcon(route))
    }
  }

  private func kindIcon(_ route: Model.Route) -> String {
    switch route.url.routeKind {
    case .loopback: "iphone"
    case .lan: "wifi"
    case .tailscale: "lock.shield"
    case .remote: "globe"
    }
  }

  @ViewBuilder
  private func kindLabel(_ route: Model.Route) -> some View {
    switch route.url.routeKind {
    case .loopback: Text("This device")
    case .lan: Text("LAN")
    case .tailscale: Text(verbatim: "Tailscale")
    case .remote: Text(verbatim: route.url.host ?? route.url.absoluteString)
    }
  }
}

extension RoutesView {
  @Observable
  class Model: ObservableObject {
    struct Route: Identifiable {
      let url: URL
      let isActive: Bool
      let isSignInURL: Bool

      var id: URL { url }
    }

    var routes: [Route]
    var addRoute: AddRouteSheet.Model?

    var activeURL: URL? { routes.first(where: \.isActive)?.url }

    func onAppear() {}
    func onMove(from source: IndexSet, to destination: Int) {}
    func onDelete(at offsets: IndexSet) {}
    func onAddRouteTapped() {}

    init(routes: [Route] = [], addRoute: AddRouteSheet.Model? = nil) {
      self.routes = routes
      self.addRoute = addRoute
    }
  }
}

extension RoutesView.Model {
  static let mock = RoutesView.Model(
    routes: [
      Route(
        url: URL(string: "http://192.168.1.5:13378")!,
        isActive: true,
        isSignInURL: false
      ),
      Route(
        url: URL(string: "https://abs.example.com")!,
        isActive: false,
        isSignInURL: true
      ),
    ]
  )
}

#Preview {
  NavigationStack {
    RoutesView(model: .mock)
  }
}
