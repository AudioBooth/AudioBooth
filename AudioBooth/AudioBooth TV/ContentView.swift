import API
import SwiftUI

struct BookChapterDestination: Hashable {
  let bookID: String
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

  @State private var homePath = NavigationPath()
  @State private var libraryPath = NavigationPath()
  @State private var searchPath = NavigationPath()
  @State private var selectedTab = 0

  var body: some View {
    Group {
      if authentication.isAuthenticated, libraries.current != nil {
        TabView(selection: $selectedTab) {
          Tab("Home", systemImage: "house", value: 0) {
            NavigationStack(path: $homePath) {
              TVHomeView(model: homeModel)
                .navigationDestination(for: String.self) { bookID in
                  TVBookDetailsView(model: TVBookDetailsViewModel(bookID: bookID))
                }
                .navigationDestination(for: BookChapterDestination.self) { dest in
                  TVBookDetailsView(model: TVBookDetailsViewModel(bookID: dest.bookID, scrollToCurrentChapter: true))
                }
                .navigationDestination(for: TVHomeView.SeriesDestination.self) { series in
                  TVLibraryView(model: TVSeriesLibraryViewModel(seriesID: series.id, seriesName: series.name))
                    .navigationDestination(for: String.self) { bookID in
                      TVBookDetailsView(model: TVBookDetailsViewModel(bookID: bookID))
                    }
                }
                .navigationDestination(for: TVHomeView.AuthorDestination.self) { author in
                  TVLibraryView(model: TVAuthorLibraryViewModel(authorID: author.id, authorName: author.name))
                    .navigationDestination(for: String.self) { bookID in
                      TVBookDetailsView(model: TVBookDetailsViewModel(bookID: bookID))
                    }
                }
            }
          }

          Tab("Library", systemImage: "books.vertical", value: 1) {
            NavigationStack(path: $libraryPath) {
              TVLibraryView(model: libraryModel)
                .navigationDestination(for: String.self) { bookID in
                  TVBookDetailsView(model: TVBookDetailsViewModel(bookID: bookID))
                }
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
                .navigationDestination(for: String.self) { bookID in
                  TVBookDetailsView(model: TVBookDetailsViewModel(bookID: bookID))
                }
                .navigationDestination(for: TVHomeView.SeriesDestination.self) { series in
                  TVLibraryView(model: TVSeriesLibraryViewModel(seriesID: series.id, seriesName: series.name))
                    .navigationDestination(for: String.self) { bookID in
                      TVBookDetailsView(model: TVBookDetailsViewModel(bookID: bookID))
                    }
                }
                .navigationDestination(for: TVHomeView.AuthorDestination.self) { author in
                  TVLibraryView(model: TVAuthorLibraryViewModel(authorID: author.id, authorName: author.name))
                    .navigationDestination(for: String.self) { bookID in
                      TVBookDetailsView(model: TVBookDetailsViewModel(bookID: bookID))
                    }
                }
            }
          }

          Tab("Settings", systemImage: "gearshape", value: 4) {
            NavigationStack {
              TVSettingsView(model: settingsModel)
            }
          }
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
        }
        .fullScreenCover(isPresented: $playerManager.isShowingPlayer) {
          if let model = playerManager.current {
            TVPlayerView(model: model, autoFocusPlay: true)
          }
        }
        .onChange(of: playerManager.bookIDForDetails) {
          guard let bookID = playerManager.bookIDForDetails else { return }
          let scrollToChapter = playerManager.scrollToCurrentChapter
          playerManager.bookIDForDetails = nil
          playerManager.scrollToCurrentChapter = false
          playerManager.isShowingPlayer = false
          homePath = NavigationPath()
          if scrollToChapter {
            homePath.append(BookChapterDestination(bookID: bookID))
          } else {
            homePath.append(bookID)
          }
          selectedTab = 0
        }
      } else {
        TVLoginView(model: loginModel)
      }
    }
  }
}
