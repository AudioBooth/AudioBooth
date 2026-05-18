import API
import Combine
import SwiftUI

struct TVSortPickerView: View {
  @ObservedObject var model: Model
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      List {
        ForEach(SortBy.bookOptions, id: \.self) { option in
          Button {
            model.onSortChanged(option)
            dismiss()
          } label: {
            HStack {
              Text(option.tvDisplayTitle)
              Spacer()
              if model.currentSort == option {
                Image(systemName: model.ascending ? "arrow.up" : "arrow.down")
                  .foregroundStyle(.tint)
              }
            }
          }
        }
      }
      .navigationTitle(Text("Sort Library"))
    }
    .background(.thickMaterial)
  }
}

extension TVSortPickerView {
  @Observable
  class Model: ObservableObject {
    var currentSort: SortBy = .title
    var ascending = true

    func onSortChanged(_ sortBy: SortBy) {}
  }
}

extension SortBy {
  var tvDisplayTitle: LocalizedStringResource {
    switch self {
    case .title: "Title"
    case .authorName: "Author Name"
    case .authorNameLF: "Author (Last, First)"
    case .author: "Author"
    case .publishedYear: "Published Year"
    case .addedAt: "Date Added"
    case .size: "File Size"
    case .duration: "Duration"
    case .numEpisodes: "# of Episodes"
    case .updatedAt: "Last Updated"
    case .progress: "Progress: Last Update"
    case .progressFinishedAt: "Progress: Finished"
    case .progressCreatedAt: "Progress: Started"
    case .birthtime: "File Birthtime"
    case .modified: "File Modified"
    case .random: "Randomly"
    }
  }
}
