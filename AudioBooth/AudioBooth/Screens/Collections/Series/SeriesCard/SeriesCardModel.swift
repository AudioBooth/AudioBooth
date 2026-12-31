import API
import Models
import SwiftUI

final class SeriesCardModel: SeriesCard.Model {
  init(series: API.Series, sortingIgnorePrefix: Bool = false) {
    let bookCovers = series.books.prefix(10).map { book in
      Cover.Model(
        url: book.coverURL(),
        title: book.title,
        author: book.authorName
      )
    }
    let progress = Self.progress(books: series.books)

    let title: String
    if sortingIgnorePrefix {
      title = series.nameIgnorePrefix ?? series.name
    } else {
      title = series.name
    }

    let seconds = series.totalDuration ?? series.books.reduce(0) { $0 + $1.duration }
    let duration: String?
    if seconds > 0 {
      duration = Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes], width: .narrow))
    } else {
      duration = nil
    }

    super.init(
      id: series.id,
      title: title,
      bookCount: series.books.count,
      bookCovers: Array(bookCovers),
      progress: progress,
      duration: duration
    )
  }

  init(_ collapsedSeries: Book.CollapsedSeries, sortingIgnorePrefix: Bool = false) {
    let coverURLs = collapsedSeries.coverURLs()
    let bookCovers = zip(coverURLs, collapsedSeries.libraryItemIds).map { url, itemID in
      Cover.Model(url: url)
    }

    let progress = Self.progress(libraryItemIds: collapsedSeries.libraryItemIds)

    let title: String
    if sortingIgnorePrefix {
      title = collapsedSeries.nameIgnorePrefix ?? collapsedSeries.name
    } else {
      title = collapsedSeries.name
    }

    super.init(
      id: collapsedSeries.id,
      title: title,
      bookCount: collapsedSeries.numBooks,
      bookCovers: bookCovers,
      progress: progress
    )
  }

  private static func progress(libraryItemIds: [String]) -> Double? {
    guard !libraryItemIds.isEmpty else { return nil }

    let totalProgress = libraryItemIds.compactMap { bookID in
      MediaProgress.progress(for: bookID)
    }.reduce(0, +)

    return totalProgress / Double(libraryItemIds.count)
  }

  static func progress(books: [Book]) -> Double? {
    guard !books.isEmpty else { return nil }

    let totalProgress = books.compactMap { book in
      MediaProgress.progress(for: book.id)
    }.reduce(0, +)

    return totalProgress / Double(books.count)
  }
}
