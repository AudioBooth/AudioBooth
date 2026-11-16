import API
import Combine
import Foundation
import Logging
import Models

final class TVLibraryViewModel: TVLibraryView.Model {
  enum Mode {
    case all
    case author(id: String, name: String)
    case series(id: String, name: String)
  }

  private let audiobookshelf = Audiobookshelf.shared
  private let mode: Mode

  private var currentPage = 0
  private var isLoadingNextPage = false
  private var loadGeneration = 0
  private let itemsPerPage = 100

  private var sortBy: SortBy = .title
  private var currentFilter: TVLibraryFilter?

  init(mode: Mode = .all) {
    self.mode = mode
    super.init()

    switch mode {
    case .all:
      showsControls = true
      sort = makeSortModel()
      filters = makeFilterModel()
      updateSummaries()
    case .author(_, let name), .series(_, let name):
      title = name
      showTitle = true
    }
  }

  override func onAppear() {
    guard items.isEmpty else { return }
    Task { await loadBooks() }
  }

  override func refresh() async {
    await filters?.refresh()
    await reload()
  }

  private func reload() async {
    loadGeneration += 1
    isLoadingNextPage = false
    currentPage = 0
    hasMorePages = true
    items.removeAll()
    await loadBooks()
  }

  override func onItemAppeared(_ item: TVLibraryView.Item) {
    guard hasMorePages, !isLoadingNextPage,
      let index = items.firstIndex(where: { $0.id == item.id }),
      index >= items.count - 10
    else { return }
    Task { await loadBooks() }
  }

  override func onSortButtonTapped() {
    showingSortPicker = true
  }

  override func onFilterButtonTapped() {
    showingFilterPicker = true
  }

  private func makeSortModel() -> TVSortPickerView.Model {
    let model = TVSortPickerViewModel()
    model.currentSort = sortBy
    model.ascending = sortAscending
    model.onChange = { [weak self] newSort, newAscending in
      guard let self else { return }
      sortBy = newSort
      sortAscending = newAscending
      updateSummaries()
      Task { await self.reload() }
    }
    return model
  }

  private func makeFilterModel() -> TVFilterPickerView.Model {
    let model = TVFilterPickerViewModel()
    model.onSelect = { [weak self] newFilter in
      guard let self else { return }
      currentFilter = newFilter
      updateSummaries()
      Task { await self.reload() }
    }
    return model
  }

  private func updateSummaries() {
    sortSummary = String(localized: sortBy.tvDisplayTitle)
    filterSummary = currentFilter?.displayName ?? String(localized: "All")
  }

  private func loadBooks() async {
    guard hasMorePages, !isLoadingNextPage else { return }

    let generation = loadGeneration
    let initialCount = items.count
    isLoadingNextPage = true
    isLoading = currentPage == 0
    defer {
      if generation == loadGeneration {
        isLoading = false
        isLoadingNextPage = false
      }
    }

    let (sort, ascending) = effectiveSort
    do {
      while hasMorePages, items.count == initialCount {
        let response = try await audiobookshelf.books.fetch(
          limit: itemsPerPage,
          page: currentPage,
          sortBy: sort,
          ascending: ascending,
          filter: effectiveFilter
        )
        guard generation == loadGeneration else { return }

        let newItems = response.results
          .filter { $0.mediaType.contains(.audiobook) }
          .map(makeItem)

        items.append(contentsOf: newItems)
        currentPage += 1
        hasMorePages = (currentPage * itemsPerPage) < response.total
      }
    } catch {
      AppLogger.general.error("Failed to load library: \(error.localizedDescription)")
    }
  }

  private var effectiveSort: (SortBy?, Bool) {
    switch mode {
    case .all: (sortBy, sortAscending)
    case .author, .series: (nil, true)
    }
  }

  private var effectiveFilter: String? {
    switch mode {
    case .all: currentFilter?.apiFilterString
    case .author(let id, _): "authors.\(Data(id.utf8).base64EncodedString())"
    case .series(let id, _): "series.\(Data(id.utf8).base64EncodedString())"
    }
  }

  private func makeItem(_ book: Book) -> TVLibraryView.Item {
    TVLibraryView.Item(
      id: book.id,
      title: book.title,
      author: subtitle(for: book),
      coverURL: book.coverURL(),
      progress: MediaProgress.progress(for: book.id),
      sequence: (book.series?.first?.sequence).flatMap { $0.isEmpty ? nil : $0 }
    )
  }

  private func subtitle(for book: Book) -> String? {
    guard case .all = mode else { return book.authorName }

    switch sortBy {
    case .publishedYear: return book.publishedYear.map { "Published \($0)" }
    case .addedAt: return "Added \(book.addedAt.shortDate)"
    case .updatedAt: return "Updated \(book.updatedAt.shortDate)"
    case .size: return book.size.map { "Size \($0.formatted(.byteCount(style: .file)))" }
    case .duration:
      return Duration.seconds(book.duration).formatted(.units(allowed: [.hours, .minutes], width: .narrow))
    case .progress:
      return progressSubtitle(for: book) { "Progress \($0.lastUpdate.shortDate)" }
    case .progressFinishedAt:
      return progressSubtitle(for: book) { progress in
        progress.isFinished
          ? "Finished \((progress.finishedAt ?? progress.lastUpdate).shortDate)"
          : book.authorName
      }
    case .progressCreatedAt:
      return progressSubtitle(for: book) { "Started \($0.lastPlayedAt.shortDate)" }
    default:
      return book.authorName
    }
  }

  private func progressSubtitle(for book: Book, _ format: (MediaProgress) -> String?) -> String? {
    guard let progress = try? MediaProgress.fetch(bookID: book.id) else { return book.authorName }
    return format(progress)
  }
}

private extension Date {
  var shortDate: String { formatted(date: .numeric, time: .omitted) }
}
