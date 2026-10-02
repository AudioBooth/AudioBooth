import API
import SwiftUI

extension View {
  @ViewBuilder
  func bookNavigationDestinations(includeBrowse: Bool = false) -> some View {
    self
      .navigationDestination(for: String.self) { bookID in
        TVBookDetailsView(model: TVBookDetailsViewModel(bookID: bookID))
      }
      .modifier(BrowseDestinationsModifier(enabled: includeBrowse))
  }
}

private struct BrowseDestinationsModifier: ViewModifier {
  let enabled: Bool

  @ViewBuilder
  func body(content: Content) -> some View {
    if enabled {
      content
        .navigationDestination(for: TVHomeView.SeriesDestination.self) { series in
          TVLibraryView(model: TVLibraryViewModel(mode: .series(id: series.id, name: series.name)))
            .bookNavigationDestinations()
        }
        .navigationDestination(for: TVHomeView.AuthorDestination.self) { author in
          TVLibraryView(model: TVLibraryViewModel(mode: .author(id: author.id, name: author.name)))
            .bookNavigationDestinations()
        }
    } else {
      content
    }
  }
}

struct ContentView: View {
  @ObservedObject private var authentication = Audiobookshelf.shared.authentication
  @ObservedObject private var libraries = Audiobookshelf.shared.libraries
  @ObservedObject private var playerManager = TVPlayerManager.shared

  @State private var homeModel = TVHomeViewModel()
  @State private var libraryModel = TVLibraryViewModel()
  @State private var searchModel = TVSearchViewModel()
  @State private var settingsModel = TVSettingsViewModel()
  @State private var loginModel = TVLoginViewModel()
  @State private var serverPickerModel = TVServerPickerViewModel()
  @State private var authenticationBannerModel = TVAuthenticationBannerViewModel()
  @State private var needsServerSelection = Audiobookshelf.shared.authentication.servers.count > 1

  @State private var homePath = NavigationPath()
  @State private var libraryPath = NavigationPath()
  @State private var searchPath = NavigationPath()
  @State private var selectedTab = 0

  var body: some View {
    Group {
      if needsServerSelection {
        TVServerPickerView(model: serverPickerModel)
          .onAppear {
            serverPickerModel.onComplete = {
              homeModel = TVHomeViewModel()
              libraryModel = TVLibraryViewModel()
              searchModel = TVSearchViewModel()
              needsServerSelection = false
            }
          }
      } else if authentication.isAuthenticated, libraries.current != nil {
        TabView(selection: $selectedTab) {
          Tab("Home", systemImage: "house", value: 0) {
            NavigationStack(path: $homePath) {
              TVHomeView(model: homeModel)
                .bookNavigationDestinations(includeBrowse: true)
            }
          }

          Tab("Library", systemImage: "books.vertical", value: 1) {
            NavigationStack(path: $libraryPath) {
              TVLibraryView(model: libraryModel)
                .bookNavigationDestinations()
            }
          }

          if let nowPlayingModel = playerManager.current {
            Tab("Now Playing", systemImage: "waveform", value: 2) {
              TVPlayerView(model: nowPlayingModel)
            }
          }

          Tab("Search", systemImage: "magnifyingglass", value: 3) {
            NavigationStack(path: $searchPath) {
              TVSearchView(model: searchModel)
                .bookNavigationDestinations(includeBrowse: true)
            }
          }

          Tab("Settings", systemImage: "gearshape", value: 4) {
            NavigationStack {
              TVSettingsView(model: settingsModel)
            }
          }
        }
        .task {
          _ = try? await Audiobookshelf.shared.filterData.fetch()
        }
        .onChange(of: selectedTab) { oldTab, newTab in
          if newTab != 0 { homePath = NavigationPath() }
          if newTab != 1 { libraryPath = NavigationPath() }
          if newTab != 3 { searchPath = NavigationPath() }
          if newTab == 0, oldTab != 0 {
            homeModel.refresh()
          }
        }
        .onChange(of: libraries.current) {
          homeModel = TVHomeViewModel()
          libraryModel = TVLibraryViewModel()
          searchModel = TVSearchViewModel()
          homePath = NavigationPath()
          libraryPath = NavigationPath()
          searchPath = NavigationPath()
          selectedTab = 0
          Task { _ = try? await Audiobookshelf.shared.filterData.fetch() }
        }
        .fullScreenCover(isPresented: $playerManager.isShowingPlayer) {
          if let model = playerManager.current {
            TVPlayerView(model: model, autoFocusPlay: true)
          }
        }
        .safeAreaInset(edge: .bottom) {
          if authentication.server?.status == .authenticationError || authenticationBannerModel.showSignIn {
            TVAuthenticationBannerView(model: authenticationBannerModel)
              .onAppear {
                authenticationBannerModel.onReauthenticated = {
                  homeModel.refresh()
                  Task { await libraryModel.refresh() }
                }
              }
          }
        }
      } else {
        TVLoginView(model: loginModel)
      }
    }
    .onOpenURL(perform: handleDeepLink)
  }

  private func handleDeepLink(_ url: URL) {
    guard url.scheme == "audiobooth", authentication.isAuthenticated, let bookID = url.pathComponents.last,
      bookID != "/"
    else { return }

    switch url.host() {
    case "open":
      selectedTab = 0
      homePath = NavigationPath([bookID])
    case "play":
      Task { await playerManager.play(bookID: bookID) }
    default:
      break
    }
  }
}
