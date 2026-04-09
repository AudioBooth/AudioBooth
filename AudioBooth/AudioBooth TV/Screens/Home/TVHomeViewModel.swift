import API
import Combine
import Foundation
import Logging
import Models

final class TVHomeViewModel: TVHomeView.Model {
  private let audiobookshelf = Audiobookshelf.shared
  private let playerManager = TVPlayerManager.shared
  private var heroBook: Book?

  override func onAppear() {
    guard sections.isEmpty else { return }
    Task {
      await AudioBoothTV.syncProgress()
      await loadContent()
    }
  }

  override func refresh() {
    Task {
      await AudioBoothTV.syncProgress()
      await loadContent()
    }
  }

  override func onPlayHero() {
    guard let heroBook else { return }
    if playerManager.current?.id == heroBook.id {
      playerManager.isShowingPlayer = true
      return
    }
    Task {
      do {
        let fullBook = try await audiobookshelf.books.fetch(id: heroBook.id)
        let playerModel = TVPlayerViewModel(book: fullBook)
        playerManager.play(playerModel)
      } catch {
        let playerModel = TVPlayerViewModel(book: heroBook)
        playerManager.play(playerModel)
      }
    }
  }

  private func loadContent() async {
    isLoading = sections.isEmpty

    do {
      let personalized = try await audiobookshelf.libraries.fetchPersonalized()

      var newSections: [TVHomeView.Section] = []

      for section in personalized.sections {
        let items: [TVHomeView.SectionItem]

        switch section.entities {
        case .books(let allBooks):
          let books = allBooks.filter { $0.mediaType.contains(.audiobook) }
          if section.id == "continue-listening", let firstBook = books.first {
            heroBook = firstBook
            heroItem = TVHomeView.HeroItem(
              id: firstBook.id,
              title: firstBook.title,
              author: firstBook.authorName,
              coverURL: firstBook.coverURL(raw: true)
            )
          }

          items = books.map { book in
            TVHomeView.SectionItem(
              id: book.id,
              title: book.title,
              subtitle: book.authorName,
              coverURL: book.coverURL(),
              progress: MediaProgress.progress(for: book.id),
              sequence: book.series?.first?.sequence.isEmpty == false ? book.series?.first?.sequence : nil,
              seriesDestination: nil,
              authorDestination: nil
            )
          }

        case .series(let seriesList):
          items = seriesList.flatMap { series in
            series.books.prefix(1).map { book in
              TVHomeView.SectionItem(
                id: series.id,
                title: series.name,
                subtitle: "\(series.books.count) books",
                coverURL: book.coverURL(),
                progress: nil,
                sequence: nil,
                seriesDestination: TVHomeView.SeriesDestination(id: series.id, name: series.name),
                authorDestination: nil
              )
            }
          }

        case .authors(let authors):
          items = authors.map { author in
            TVHomeView.SectionItem(
              id: author.id,
              title: author.name,
              subtitle: author.numBooks.map { "\($0) books" },
              coverURL: author.imageURL,
              progress: nil,
              sequence: nil,
              seriesDestination: nil,
              authorDestination: TVHomeView.AuthorDestination(id: author.id, name: author.name)
            )
          }

        case .podcasts, .episodes, .unknown:
          continue
        }

        guard !items.isEmpty else { continue }

        newSections.append(
          TVHomeView.Section(
            id: section.id,
            title: section.label,
            items: items
          )
        )
      }

      sections = newSections
    } catch {
      AppLogger.general.error("Failed to load home: \(error.localizedDescription)")
    }

    isLoading = false
  }
}
