import API
import Combine
import SwiftUI

struct TVLibraryView: View {
  @ObservedObject var model: Model

  var body: some View {
    Group {
      if model.isLoading && model.items.isEmpty {
        ProgressView("Loading library...")
      } else if model.items.isEmpty {
        ContentUnavailableView(
          "No Audiobooks",
          systemImage: "book.closed",
          description: Text("Your library is empty.")
        )
      } else {
        grid
      }
    }
    .onAppear(perform: model.onAppear)
    .refreshable {
      await model.refresh()
    }
  }

  var grid: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 40) {
        if model.showTitle {
          Text(model.title)
            .font(.largeTitle)
            .bold()
            .padding(.horizontal)
        }

        LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 40)], spacing: 40) {
          ForEach(model.items) { item in
            NavigationLink(value: item.id) {
              TVCover(url: item.coverURL, progress: item.progress, sequence: item.sequence)
                .hoverEffect(.highlight)

              TVCardLabel(title: item.title, subtitle: item.author, width: 240)
            }
            .onAppear {
              model.onItemAppeared(item)
            }
          }
        }
        .padding()
        .buttonStyle(.borderless)
        .focusSection()
        .scrollClipDisabled()
      }
    }
  }
}

extension TVLibraryView {
  struct Item: Identifiable {
    let id: String
    let title: String
    let author: String?
    let coverURL: URL?
    let progress: Double?
    let sequence: String?
  }

  @Observable
  class Model: ObservableObject {
    var items: [Item]
    var isLoading: Bool
    var title: String
    var showTitle: Bool
    var hasMorePages: Bool

    func onAppear() {}
    func refresh() async {}
    func onItemAppeared(_ item: Item) {}

    init(
      items: [Item] = [],
      isLoading: Bool = false,
      title: String = "Library",
      showTitle: Bool = false,
      hasMorePages: Bool = true
    ) {
      self.items = items
      self.isLoading = isLoading
      self.title = title
      self.showTitle = showTitle
      self.hasMorePages = hasMorePages
    }
  }
}
