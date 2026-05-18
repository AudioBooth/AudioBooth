import API
import Combine
import SwiftUI

struct TVLibraryView: View {
  @ObservedObject var model: Model

  var body: some View {
    Group {
      if model.isLoading && model.items.isEmpty {
        ProgressView("Loading library...")
      } else if model.items.isEmpty && !model.showsControls {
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
    .fullScreenCover(isPresented: $model.showingSortPicker) {
      if let sort = model.sort {
        TVSortPickerView(model: sort)
      }
    }
    .fullScreenCover(isPresented: $model.showingFilterPicker) {
      if let filters = model.filters {
        TVFilterPickerView(model: filters)
      }
    }
  }

  private var grid: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 40) {
        if model.showTitle {
          Text(model.title)
            .font(.largeTitle)
            .bold()
            .padding(.horizontal)
        }

        if model.showsControls {
          controls
            .padding(.horizontal)
            .focusSection()
        }

        if model.items.isEmpty {
          ContentUnavailableView(
            "No Results",
            systemImage: "line.3.horizontal.decrease.circle",
            description: Text("No audiobooks match your filter.")
          )
          .padding(.top, 80)
        } else {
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

  private var controls: some View {
    HStack(spacing: 24) {
      Button(action: model.onSortButtonTapped) {
        Label(model.sortSummary, systemImage: model.sortAscending ? "arrow.up" : "arrow.down")
      }

      Button(action: model.onFilterButtonTapped) {
        Label(model.filterSummary, systemImage: "line.3.horizontal.decrease.circle")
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
    var items: [Item] = []
    var isLoading = false
    var title = "Library"
    var showTitle = false
    var hasMorePages = true
    var showsControls = false
    var sortSummary = ""
    var sortAscending = true
    var filterSummary = ""
    var showingSortPicker = false
    var showingFilterPicker = false
    var sort: TVSortPickerView.Model?
    var filters: TVFilterPickerView.Model?

    func onAppear() {}
    func refresh() async {}
    func onItemAppeared(_ item: Item) {}
    func onSortButtonTapped() {}
    func onFilterButtonTapped() {}
  }
}
