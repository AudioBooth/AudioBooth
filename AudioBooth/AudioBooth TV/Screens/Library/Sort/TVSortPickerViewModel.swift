import API
import Foundation

final class TVSortPickerViewModel: TVSortPickerView.Model {
  var onChange: ((SortBy, Bool) -> Void)?

  override func onSortChanged(_ sortBy: SortBy) {
    if currentSort == sortBy {
      ascending.toggle()
    } else {
      currentSort = sortBy
      ascending = true
    }
    onChange?(currentSort, ascending)
  }
}
