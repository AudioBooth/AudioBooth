import API
import Combine
import Foundation
import Logging
import Models

final class TVSearchViewModel: TVSearchView.Model {
  private let audiobookshelf = Audiobookshelf.shared
  private var searchTask: Task<Void, Never>?

  override func onSearchChanged(_ query: String) {
    searchTask?.cancel()

    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)

    if trimmed.isEmpty {
      books = []
      series = []
      authors = []
      suggestions = []
      isLoading = false
      return
    }

    searchTask = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(400))

      guard let self, !Task.isCancelled else { return }

      await self.performSearch(query: trimmed)
    }
  }

  private func performSearch(query: String) async {
    isLoading = true

    do {
      let response = try await audiobookshelf.search.search(query: query)

      guard !Task.isCancelled else { return }

      books = response.book.filter { $0.libraryItem.mediaType.contains(.audiobook) }.map { searchBook in
        let book = searchBook.libraryItem
        return TVSearchView.BookItem(
          id: book.id,
          title: book.title,
          subtitle: book.authorName,
          coverURL: book.coverURL(),
          progress: MediaProgress.progress(for: book.id),
          sequence: book.series?.first?.sequence.isEmpty == false ? book.series?.first?.sequence : nil
        )
      }

      series = response.series.map { series in
        TVSearchView.SeriesItem(
          id: series.id,
          name: series.name,
          coverURL: series.books.first?.coverURL(),
          bookCount: series.books.count
        )
      }

      authors = response.authors.map { author in
        TVSearchView.AuthorItem(
          id: author.id,
          name: author.name,
          imageURL: author.imageURL,
          numBooks: author.numBooks
        )
      }

      var allSuggestions: [String] = []
      for author in response.authors.prefix(3) {
        allSuggestions.append(author.name)
      }
      for s in response.series.prefix(3) {
        allSuggestions.append(s.name)
      }
      for narrator in response.narrators.prefix(3) {
        allSuggestions.append(narrator.name)
      }
      suggestions = allSuggestions
    } catch {
      guard !Task.isCancelled else { return }
      AppLogger.general.error("Search failed: \(error.localizedDescription)")
    }

    isLoading = false
  }
}
