import API
import Combine
import Foundation
import Logging
import Models

final class TVLibraryViewModel: TVLibraryView.Model {
  private let audiobookshelf = Audiobookshelf.shared

  private var currentPage = 0
  private var isLoadingNextPage = false
  private let itemsPerPage = 100

  override func onAppear() {
    guard items.isEmpty else { return }
    Task {
      await loadBooks()
    }
  }

  override func refresh() async {
    currentPage = 0
    hasMorePages = true
    items.removeAll()
    await loadBooks()
  }

  override func onItemAppeared(_ item: TVLibraryView.Item) {
    guard hasMorePages, !isLoadingNextPage else { return }
    guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }

    if index >= items.count - 10 {
      Task {
        await loadBooks()
      }
    }
  }

  private func loadBooks() async {
    guard hasMorePages, !isLoadingNextPage else { return }

    isLoadingNextPage = true
    isLoading = currentPage == 0

    do {
      let response = try await audiobookshelf.books.fetch(
        limit: itemsPerPage,
        page: currentPage,
        sortBy: .title,
        ascending: true
      )

      let newItems = response.results.filter { $0.mediaType.contains(.audiobook) }.map { book in
        TVLibraryView.Item(
          id: book.id,
          title: book.title,
          author: book.authorName,
          coverURL: book.coverURL(),
          progress: MediaProgress.progress(for: book.id),
          sequence: book.series?.first?.sequence.isEmpty == false ? book.series?.first?.sequence : nil
        )
      }

      items.append(contentsOf: newItems)
      currentPage += 1
      hasMorePages = (currentPage * itemsPerPage) < response.total
    } catch {
      AppLogger.general.error("Failed to load library: \(error.localizedDescription)")
    }

    isLoading = false
    isLoadingNextPage = false
  }
}
