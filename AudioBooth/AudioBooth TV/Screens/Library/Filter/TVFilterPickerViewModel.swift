import API
import Foundation
import Logging

final class TVFilterPickerViewModel: TVFilterPickerView.Model {
  private let audiobookshelf = Audiobookshelf.shared

  var onSelect: ((TVLibraryFilter?) -> Void)?

  override func onAppear() {
    if let cached = audiobookshelf.libraries.getCachedFilterData() {
      applyFilterData(cached)
    }

    Task {
      do {
        let data = try await audiobookshelf.libraries.fetchFilterData()
        applyFilterData(data)
      } catch {
        AppLogger.general.error("Failed to fetch filter data: \(error.localizedDescription)")
      }
    }
  }

  override func onFilterChanged(_ filter: TVLibraryFilter?) {
    selectedFilter = filter
    onSelect?(filter)
  }

  private func applyFilterData(_ data: FilterData) {
    authors = data.authors
    genres = data.genres.sorted()
    narrators = data.narrators.sorted()
    series = data.series
    tags = data.tags.sorted()
    languages = data.languages.sorted()
    publishers = data.publishers.sorted()
    publishedDecades = data.publishedDecades.sorted(by: >)
  }
}
