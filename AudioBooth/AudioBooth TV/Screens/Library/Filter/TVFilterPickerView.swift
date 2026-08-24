import API
import Combine
import SwiftUI

struct TVFilterPickerView: View {
  @ObservedObject var model: Model
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      List {
        Section {
          row(title: String(localized: "All"), isSelected: model.selectedFilter == nil) {
            apply(nil)
          }
        }

        stringCategory("Progress", kind: .progress, items: model.progressOptions, filter: TVLibraryFilter.progress)
        if !model.authors.isEmpty {
          category(title: String(localized: "Authors"), kind: .authors) {
            ForEach(model.authors) { author in
              row(
                title: author.name,
                isSelected: model.selectedFilter == .authors(author.id, author.name)
              ) {
                apply(.authors(author.id, author.name))
              }
            }
          }
        }
        stringCategory("Genres", kind: .genres, items: model.genres, filter: TVLibraryFilter.genres)
        stringCategory("Narrators", kind: .narrators, items: model.narrators, filter: TVLibraryFilter.narrators)
        if !model.series.isEmpty {
          category(title: String(localized: "Series"), kind: .series) {
            ForEach(model.series) { series in
              row(
                title: series.name,
                isSelected: model.selectedFilter == .series(series.id, series.name)
              ) {
                apply(.series(series.id, series.name))
              }
            }
          }
        }
        stringCategory("Tags", kind: .tags, items: model.tags, filter: TVLibraryFilter.tags)
        stringCategory("Languages", kind: .languages, items: model.languages, filter: TVLibraryFilter.languages)
        stringCategory("Publishers", kind: .publishers, items: model.publishers, filter: TVLibraryFilter.publishers)
        stringCategory(
          "Published Decades",
          kind: .publishedDecades,
          items: model.publishedDecades,
          filter: TVLibraryFilter.publishedDecades
        )

        Section {
          row(title: String(localized: "Explicit"), isSelected: model.selectedFilter == .explicit) {
            apply(.explicit)
          }
          row(title: String(localized: "Abridged"), isSelected: model.selectedFilter == .abridged) {
            apply(.abridged)
          }
        }
      }
      .navigationTitle(Text("Filter Library"))
    }
    .background(.thickMaterial)
    .onAppear(perform: model.onAppear)
  }

  private func apply(_ filter: TVLibraryFilter?) {
    model.onFilterChanged(filter)
    dismiss()
  }

  @ViewBuilder
  private func stringCategory(
    _ title: LocalizedStringResource,
    kind: Category,
    items: [String],
    filter: @escaping (String) -> TVLibraryFilter
  ) -> some View {
    if !items.isEmpty {
      category(title: String(localized: title), kind: kind) {
        ForEach(items, id: \.self) { item in
          row(title: item, isSelected: model.selectedFilter == filter(item)) {
            apply(filter(item))
          }
        }
      }
    }
  }

  @ViewBuilder
  private func row(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack {
        Text(title)
        Spacer()
        if isSelected {
          Image(systemName: "checkmark")
            .foregroundStyle(.tint)
        }
      }
    }
  }

  @ViewBuilder
  private func category<Content: View>(
    title: String,
    kind: Category,
    @ViewBuilder content: () -> Content
  ) -> some View {
    Section {
      NavigationLink {
        List {
          content()
        }
        .navigationTitle(Text(title))
      } label: {
        HStack {
          Text(title)
          Spacer()
          if model.selectedFilter?.categoryName == kind.rawValue {
            Image(systemName: "checkmark.circle.fill")
              .foregroundStyle(.tint)
          }
        }
      }
    }
  }

  enum Category: String {
    case progress, authors, genres, narrators, series, tags, languages, publishers, publishedDecades
  }
}

extension TVFilterPickerView {
  @Observable
  class Model: ObservableObject {
    var progressOptions: [String] = ["Finished", "In Progress", "Not Started", "Not Finished"]
    var authors: [FilterData.Author] = []
    var genres: [String] = []
    var narrators: [String] = []
    var series: [FilterData.Series] = []
    var tags: [String] = []
    var languages: [String] = []
    var publishers: [String] = []
    var publishedDecades: [String] = []
    var selectedFilter: TVLibraryFilter?

    func onAppear() {}
    func onFilterChanged(_ filter: TVLibraryFilter?) {}
    func refresh() async {}
  }
}
