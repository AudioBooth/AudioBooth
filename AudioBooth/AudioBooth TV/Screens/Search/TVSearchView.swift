import API
import Combine
import SwiftUI

struct TVSearchView: View {
  @ObservedObject var model: Model
  @State private var searchText = ""

  private var hasNoResults: Bool {
    model.books.isEmpty && model.series.isEmpty && model.authors.isEmpty
  }

  var body: some View {
    ScrollView(.vertical) {
      if hasNoResults, !searchText.isEmpty, !model.isLoading {
        ContentUnavailableView.search(text: searchText)
      } else {
        VStack(alignment: .leading, spacing: 40) {
          if !model.books.isEmpty {
            sectionView(title: "Books") {
              ForEach(model.books) { item in
                NavigationLink(value: item.id) {
                  TVCover(url: item.coverURL, progress: item.progress, sequence: item.sequence)
                    .hoverEffect(.highlight)
                    .frame(width: 240, height: 240)

                  TVCardLabel(title: item.title, subtitle: item.subtitle, width: 240)
                }
              }
            }
          }

          if !model.series.isEmpty {
            sectionView(title: "Series") {
              ForEach(model.series) { item in
                NavigationLink(value: TVHomeView.SeriesDestination(id: item.id, name: item.name)) {
                  TVCover(url: item.coverURL, progress: nil, sequence: nil)
                    .hoverEffect(.highlight)
                    .frame(width: 240, height: 240)

                  TVCardLabel(
                    title: item.name,
                    subtitle: String(
                      AttributedString(localized: "^[\(item.bookCount) book](inflect: true)").characters
                    ),
                    width: 240
                  )
                }
              }
            }
          }

          if !model.authors.isEmpty {
            sectionView(title: "Authors") {
              ForEach(model.authors) { item in
                NavigationLink(value: TVHomeView.AuthorDestination(id: item.id, name: item.name)) {
                  TVCover(url: item.imageURL, progress: nil, sequence: nil)
                    .hoverEffect(.highlight)
                    .frame(width: 240, height: 240)

                  TVCardLabel(
                    title: item.name,
                    subtitle: item.numBooks.map {
                      String(AttributedString(localized: "^[\($0) book](inflect: true)").characters)
                    },
                    width: 240
                  )
                }
              }
            }
          }
        }
      }
    }
    .scrollClipDisabled()
    .searchable(text: $searchText)
    .searchSuggestions {
      ForEach(model.suggestions, id: \.self) { suggestion in
        Text(suggestion)
          .searchCompletion(suggestion)
      }
    }
    .onChange(of: searchText) {
      model.onSearchChanged(searchText)
    }
    .overlay {
      if model.isLoading {
        ProgressView()
      }
    }
  }

  func sectionView<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 16) {
      Text(title)
        .font(.title3)
        .fontWeight(.semibold)
        .padding(.horizontal, 60)

      ScrollView(.horizontal) {
        LazyHStack(spacing: 40) {
          content()
        }
        .padding(.horizontal, 60)
      }
      .scrollClipDisabled()
      .buttonStyle(.borderless)
      .focusSection()
    }
  }
}

extension TVSearchView {
  struct BookItem: Identifiable {
    let id: String
    let title: String
    let subtitle: String?
    let coverURL: URL?
    let progress: Double?
    let sequence: String?
  }

  struct SeriesItem: Identifiable {
    let id: String
    let name: String
    let coverURL: URL?
    let bookCount: Int
  }

  struct AuthorItem: Identifiable {
    let id: String
    let name: String
    let imageURL: URL?
    let numBooks: Int?
  }

  @Observable
  class Model: ObservableObject {
    var books: [BookItem] = []
    var series: [SeriesItem] = []
    var authors: [AuthorItem] = []
    var suggestions: [String] = []
    var isLoading = false

    func onSearchChanged(_ query: String) {}
  }
}
