import API
import Foundation
import Models

final class LibraryPageModel: LibraryPage.Model {
  private let audiobookshelf = Audiobookshelf.shared
  private let playerManager = PlayerManager.shared

  private var fetched: [LibraryView.Item] = []

  private var filter: FilterPicker.Model.Filter?
  private var sortBy: SortBy?
  private var libraryID: String?

  private var currentPage: Int = 0
  private var isLoadingNextPage: Bool = false
  private let itemsPerPage: Int = 100
  private var loadTask: Task<Void, Never>?
  private var loadGeneration = 0
  private var seriesDurations: Task<[String: Double]?, Never>?

  init() {
    let preferences = UserPreferences.shared
    self.filter = preferences.libraryFilter == .all ? nil : preferences.libraryFilter
    self.sortBy = preferences.librarySortBy

    super.init(
      hasMorePages: true,
      isRoot: true,
      sortOptions: SortBy.bookOptions,
      currentSort: preferences.librarySortBy,
      showCollapseSeries: true,
      search: SearchViewModel(),
      title: "Library"
    )

    self.ascending = preferences.librarySortAscending

    self.filters = FilterPickerModel(currentFilter: filter, source: .library)

    self.actions = Self.collectionActions
  }

  init(destination: NavigationDestination) {
    switch destination {
    case .series(let id, let name, let libraryID):
      self.filter = .series(id, name)
      self.libraryID = libraryID
      super.init(
        hasMorePages: true,
        isRoot: false,
        title: name
      )
    case .authorLibrary(let id, let name, let libraryID):
      self.filter = .authors(id, name)
      self.libraryID = libraryID
      super.init(
        hasMorePages: true,
        isRoot: false,
        sortOptions: SortBy.bookOptions,
        title: name
      )
    case .narrator(let name, let libraryID):
      self.filter = .narrators(name)
      self.libraryID = libraryID
      super.init(
        hasMorePages: true,
        isRoot: false,
        sortOptions: SortBy.bookOptions,
        title: name
      )
    case .genre(let name, let libraryID):
      self.filter = .genres(name)
      self.libraryID = libraryID
      super.init(
        hasMorePages: true,
        isRoot: false,
        title: name
      )
    case .tag(let name, let libraryID):
      self.filter = .tags(name)
      self.libraryID = libraryID
      super.init(
        hasMorePages: true,
        isRoot: false,
        title: name
      )
    case .author, .book, .playlist, .collection, .offline, .stats, .podcast, .podcastFeed:
      fatalError("LibraryPageModel cannot be initialized with a \(destination) destination")
    }

    self.search = SearchViewModel()

    self.actions = Self.collectionActions.union(.playAll)
  }

  private static var collectionActions: LibraryPage.Model.Actions {
    var available: LibraryPage.Model.Actions = [.addToPlaylist]
    if Audiobookshelf.shared.authentication.server?.permissions?.update == true {
      available.insert(.addToCollection)
    }
    return available
  }

  override func onAppear() {
    updateActions()
    guard fetched.isEmpty, loadTask == nil else { return }

    loadTask = Task {
      await loadBooks()
    }
  }

  override func refresh() async {
    loadTask?.cancel()
    loadTask = nil
    loadGeneration += 1
    exitSelection()
    isLoading = true
    isLoadingNextPage = false
    currentPage = 0
    hasMorePages = true
    seriesDurations = nil
    fetched.removeAll()
    items.removeAll()

    if isRoot {
      await filters?.refresh()
    }

    await loadBooks()
  }

  override func onSortOptionTapped(_ sortBy: SortBy) {
    if self.sortBy == sortBy {
      ascending.toggle()
    } else {
      self.sortBy = sortBy
      currentSort = sortBy
      ascending = true
    }

    if isRoot {
      let preferences = UserPreferences.shared
      preferences.librarySortBy = sortBy
      preferences.librarySortAscending = ascending
    }

    Task {
      await refresh()
    }
  }

  override func onSearchChanged(_ searchText: String) {
    if searchText.isEmpty {
      items = fetched
    } else {
      let searchTerm = searchText.lowercased()
      items = fetched.filter { item in

        let title: String =
          switch item {
          case .book(let model): model.title
          case .series(let model): model.title
          }

        return title.lowercased().contains(searchTerm)
      }
    }
  }

  override func loadNextPageIfNeeded() {
    guard loadTask == nil, search.searchText.isEmpty else { return }
    loadTask = Task {
      await loadBooks()
    }
  }

  override func onDisplayModeTapped() {
    let preferences = UserPreferences.shared
    preferences.libraryDisplayMode = preferences.libraryDisplayMode == .card ? .row : .card
  }

  override func onCollapseSeriesToggled() {
    exitSelection()
    Task {
      await refresh()
    }
  }

  override func onSelectTapped() {
    isSelecting = true
    selectedIDs = []
  }

  override func onCancelSelectTapped() {
    exitSelection()
  }

  override func onSelectAllTapped() {
    if selectedIDs.count == selectableCount {
      selectedIDs = []
    } else {
      selectedIDs = items.compactMap { item in
        if case .book(let model) = item { model.id } else { nil }
      }
    }
  }

  override func onToggleSelection(_ id: String) {
    if let index = selectedIDs.firstIndex(of: id) {
      selectedIDs.remove(at: index)
    } else {
      selectedIDs.append(id)
    }
  }

  override func onAddSelectionTapped(mode: CollectionMode) {
    guard !selectedIDs.isEmpty else { return }
    collectionSelector = CollectionSelectorSheetModel(bookIDs: selectedIDs, mode: mode)
  }

  private func exitSelection() {
    isSelecting = false
    selectedIDs = []
  }

  override func onDownloadAllTapped() {
    for case let .book(model) in items {
      model.contextMenu?.onDownloadTapped()
    }
  }

  override func onPlayAllTapped() {
    start(.play)
  }

  override func onPlaySelectedTapped() {
    perform(.play, with: selectedBooks)
    exitSelection()
  }

  override func onAddToQueueTapped() {
    if isSelecting {
      perform(.addToQueue, with: selectedBooks)
      exitSelection()
    } else {
      start(.addToQueue)
    }
  }

  override func onQueueChoiceSelected(_ choice: QueueChoice, scope: QueueChoice.Scope) {
    switch scope {
    case .unfinished: perform(choice.action, with: allBooks.filter { MediaProgress.progress(for: $0.id) < 1.0 })
    case .all: perform(choice.action, with: allBooks)
    }
  }

  override func onResetAllProgressTapped() {
    if isSelecting {
      guard !selectedIDs.isEmpty else { return }
      for book in selectedBooks {
        book.contextMenu?.onResetProgressTapped()
      }
      exitSelection()
    } else {
      for book in allBooks {
        book.contextMenu?.onResetProgressTapped()
      }
      actions.remove(.resetProgress)
      actions.insert(.markAsFinished)
    }
  }

  override func onMarkAllFinishedTapped() {
    if isSelecting {
      guard !selectedIDs.isEmpty else { return }
      for book in selectedBooks {
        book.contextMenu?.onMarkAsFinishedTapped()
      }
      exitSelection()
    } else {
      for book in allBooks {
        book.contextMenu?.onMarkAsFinishedTapped()
      }
      actions.remove(.markAsFinished)
      actions.insert(.resetProgress)
    }
  }

  private var allBooks: [BookCard.Model] {
    items.compactMap { item in
      if case .book(let model) = item { model } else { nil }
    }
  }

  private var selectedBooks: [BookCard.Model] {
    allBooks.filter { selectedIDs.contains($0.id) }
  }

  private func start(_ action: QueueChoice.Action) {
    let books = allBooks
    let unfinishedCount = books.count { MediaProgress.progress(for: $0.id) < 1.0 }
    if unfinishedCount == 0 || unfinishedCount == books.count {
      perform(action, with: books)
    } else {
      queueChoice = QueueChoice(action: action, unfinishedCount: unfinishedCount, totalCount: books.count)
    }
  }

  private func perform(_ action: QueueChoice.Action, with books: [BookCard.Model]) {
    let items = books.map { book in
      QueueItem(
        bookID: book.id,
        title: book.title,
        details: book.author,
        coverURL: book.cover.url,
        podcastID: book.podcastID
      )
    }

    switch action {
    case .play:
      playerManager.playAll(items)
    case .addToQueue:
      for item in items {
        playerManager.addToQueue(item)
      }
    }
  }

  private func updateActions() {
    guard case .series = filter else { return }
    var updatedActions = actions.intersection([.addToPlaylist, .addToCollection, .playAll])
    for case let .book(model) in items {
      let progress = MediaProgress.progress(for: model.id)
      if progress > 0 {
        updatedActions.insert(.resetProgress)
      }
      if progress < 1.0 {
        updatedActions.insert(.markAsFinished)
      }
    }
    actions = updatedActions
  }

  override func onFilterButtonTapped() {
    showingFilterSelection = true
  }

  override func onFilterPreferenceChanged(_ newFilter: FilterPicker.Model.Filter) {
    let resolved = newFilter == .all ? nil : newFilter
    guard filter != resolved else { return }

    filter = resolved

    Task {
      await refresh()
    }
  }

  private func loadBooks() async {
    guard hasMorePages && !isLoadingNextPage && search.searchText.isEmpty else { return }

    let generation = loadGeneration
    isLoadingNextPage = true
    isLoading = currentPage == 0
    pageLoadFailed = false

    do {
      let filter = self.filter?.queryValue

      let preferences = UserPreferences.shared
      let collapseSeries = isRoot && preferences.collapseSeriesInLibrary
      let response = try await audiobookshelf.books.fetch(
        limit: itemsPerPage,
        page: currentPage,
        sortBy: self.sortBy,
        ascending: ascending,
        collapseSeries: collapseSeries,
        filter: filter,
        libraryID: libraryID
      )

      guard generation == loadGeneration else { return }

      var newItems = [LibraryView.Item]()
      var seriesCards = [SeriesCardModel]()
      let ignorePrefix = isRoot && (audiobookshelf.authentication.server?.sortingIgnorePrefix ?? false)
      for book in response.results {
        if let collapsedSeries = book.collapsedSeries {
          let model = SeriesCardModel(collapsedSeries, sortingIgnorePrefix: ignorePrefix)
          seriesCards.append(model)
          newItems.append(.series(model))
        } else {
          let bookCard: BookCardModel
          if case .series = self.filter {
            bookCard = BookCardModel(book, sortBy: .title, options: .showSequence)
          } else if ignorePrefix {
            bookCard = BookCardModel(book, sortBy: self.sortBy, options: .ignorePrefix)
          } else {
            bookCard = BookCardModel(book, sortBy: self.sortBy)
          }
          newItems.append(.book(bookCard))
        }
      }

      if currentPage == 0 {
        fetched = newItems
      } else {
        fetched.append(contentsOf: newItems)
      }

      if isRoot || search.searchText.isEmpty {
        items = fetched
      } else {
        onSearchChanged(search.searchText)
      }

      currentPage += 1

      if !seriesCards.isEmpty {
        Task { await fillSeriesDurations(seriesCards, generation: generation) }
      }

      totalCount = response.total
      hasMorePages = (currentPage * itemsPerPage) < response.total
    } catch {
      guard generation == loadGeneration else { return }

      pageLoadFailed = true
      if currentPage == 0 {
        fetched = []
        items = []
      }
    }

    updateActions()
    isLoadingNextPage = false
    isLoading = false
    loadTask = nil
  }

  private func fillSeriesDurations(_ cards: [SeriesCardModel], generation: Int) async {
    if seriesDurations == nil {
      seriesDurations = Task { try? await fetchSeriesDurations() }
    }
    guard let durations = await seriesDurations?.value, generation == loadGeneration else { return }

    for card in cards {
      card.duration = durations[card.id]
    }
  }

  private func fetchSeriesDurations() async throws -> [String: Double] {
    let pageSize = 100
    var durations: [String: Double] = [:]
    var page = 0

    while true {
      let response = try await audiobookshelf.series.fetch(limit: pageSize, page: page)
      for series in response.results {
        durations[series.id] = series.totalDuration ?? series.books.reduce(0) { $0 + $1.duration }
      }
      page += 1
      if response.results.isEmpty || page * pageSize >= response.total { break }
    }

    return durations
  }
}
