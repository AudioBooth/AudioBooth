import API
import Combine
import Foundation
import Logging
import Models

final class TVHomeViewModel: TVHomeView.Model {
  private let audiobookshelf = Audiobookshelf.shared
  private let playerManager = TVPlayerManager.shared
  private var cancellables = Set<AnyCancellable>()

  override init() {
    super.init()
    playerManager.$current
      .compactMap { $0 }
      .sink { [weak self] player in
        self?.heroItem = TVHomeView.HeroItem(
          id: player.id,
          title: player.title,
          author: player.author,
          coverURL: player.coverURL
        )
      }
      .store(in: &cancellables)
  }

  override func onAppear() {
    guard sections.isEmpty else { return }
    refresh()
  }

  override func refresh() {
    Task {
      await AudioBoothTV.syncProgress()
      await loadContent()
    }
  }

  override func onPlayHero() {
    guard let heroItem else { return }
    Task { await playerManager.play(bookID: heroItem.id) }
  }

  private func loadContent() async {
    isLoading = sections.isEmpty
    defer { isLoading = false }

    guard let personalized = try? await audiobookshelf.libraries.fetchPersonalized() else {
      AppLogger.general.error("Failed to load home")
      return
    }
    sections = personalized.sections.compactMap(makeSection)

    Task { await TVTopShelfManager.shared.update(with: personalized.sections) }
  }

  private func makeSection(from section: Personalized.Section) -> TVHomeView.Section? {
    let items: [TVHomeView.SectionItem]
    switch section.entities {
    case .books(let allBooks):
      let books = allBooks.filter { $0.mediaType.contains(.audiobook) }
      if section.id == "continue-listening", playerManager.current == nil, let first = books.first {
        heroItem = TVHomeView.HeroItem(
          id: first.id,
          title: first.title,
          author: first.authorName,
          coverURL: first.coverURL(raw: true)
        )
      }
      items = books.map(bookItem)
    case .series(let list):
      items = list.compactMap(seriesItem)
    case .authors(let authors):
      items = authors.map(authorItem)
    case .podcasts, .episodes, .unknown:
      return nil
    }

    guard !items.isEmpty else { return nil }
    return TVHomeView.Section(id: section.id, title: section.label, items: items)
  }

  private func bookItem(_ book: Book) -> TVHomeView.SectionItem {
    TVHomeView.SectionItem(
      id: book.id,
      title: book.title,
      subtitle: book.authorName,
      coverURL: book.coverURL(),
      progress: MediaProgress.progress(for: book.id),
      sequence: (book.series?.first?.sequence).flatMap { $0.isEmpty ? nil : $0 },
      destination: .book(id: book.id)
    )
  }

  private func seriesItem(_ series: API.Series) -> TVHomeView.SectionItem? {
    guard let book = series.books.first else { return nil }
    return TVHomeView.SectionItem(
      id: series.id,
      title: series.name,
      subtitle: String(AttributedString(localized: "^[\(series.books.count) book](inflect: true)").characters),
      coverURL: book.coverURL(),
      progress: nil,
      sequence: nil,
      destination: .series(.init(id: series.id, name: series.name))
    )
  }

  private func authorItem(_ author: API.Author) -> TVHomeView.SectionItem {
    TVHomeView.SectionItem(
      id: author.id,
      title: author.name,
      subtitle: author.numBooks.map { String(AttributedString(localized: "^[\($0) book](inflect: true)").characters) },
      coverURL: author.imageURL,
      progress: nil,
      sequence: nil,
      destination: .author(.init(id: author.id, name: author.name))
    )
  }
}
