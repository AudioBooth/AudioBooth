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

      await performSearch(query: trimmed)
    }
  }

  private func performSearch(query: String) async {
    isLoading = true

    do {
      let response = try await audiobookshelf.search.search(query: query)

      guard !Task.isCancelled else { return }

      books = response.book
        .filter { $0.libraryItem.mediaType.contains(.audiobook) }
        .map { searchBook in
          let book = searchBook.libraryItem
          return TVSearchView.BookItem(
            id: book.id,
            title: book.title,
            subtitle: book.authorName,
            coverURL: book.coverURL(),
            progress: MediaProgress.progress(for: book.id),
            sequence: (book.series?.first?.sequence).flatMap { $0.isEmpty ? nil : $0 }
          )
        }

      series = response.series.map {
        TVSearchView.SeriesItem(
          id: $0.id,
          name: $0.name,
          coverURL: $0.books.first?.coverURL(),
          bookCount: $0.books.count
        )
      }

      authors = response.authors.map {
        TVSearchView.AuthorItem(id: $0.id, name: $0.name, imageURL: $0.imageURL, numBooks: $0.numBooks)
      }

      suggestions =
        response.authors.prefix(3).map(\.name)
        + response.series.prefix(3).map(\.name)
        + response.narrators.prefix(3).map(\.name)
    } catch {
      guard !Task.isCancelled else { return }
      AppLogger.general.error("Search failed: \(error.localizedDescription)")
    }

    isLoading = false
  }
}
