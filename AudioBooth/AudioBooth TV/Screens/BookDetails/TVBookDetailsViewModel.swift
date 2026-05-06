import API
import Combine
import Foundation
import Logging
import Models

final class TVBookDetailsViewModel: TVBookDetailsView.Model {
  private let audiobookshelf = Audiobookshelf.shared
  private let playerManager = TVPlayerManager.shared
  private let bookID: String
  private var book: Book?

  init(bookID: String, scrollToCurrentChapter: Bool = false) {
    self.bookID = bookID
    super.init(scrollToCurrentChapter: scrollToCurrentChapter)
  }

  override func onAppear() {
    guard book == nil else { return }
    Task {
      await loadBook()
    }
  }

  override func onPlayTapped() {
    guard let book else { return }
    let playerModel = TVPlayerViewModel(book: book)
    playerManager.play(playerModel)
  }

  override func onChapterTapped(_ chapter: TVBookDetailsView.ChapterItem) {
    guard let book else { return }
    let playerModel = TVPlayerViewModel(book: book, startTime: chapter.start)
    playerManager.play(playerModel)
  }

  private func loadBook() async {
    isLoading = true

    do {
      let book = try await audiobookshelf.books.fetch(id: bookID)
      self.book = book

      title = book.title
      author = book.authorName
      narrator = book.media.metadata.narratorName
      coverURL = book.coverURL()
      bookDescription = book.description ?? book.descriptionPlain
      duration = book.duration

      if let mediaProgress = try? await audiobookshelf.libraries.fetchMediaProgress(bookID: bookID) {
        progress = mediaProgress.progress
        currentTime = mediaProgress.currentTime
      }

      seriesName = book.series?.first.map { series in
        if !series.sequence.isEmpty {
          return "\(series.name) #\(series.sequence)"
        }
        return series.name
      }

      chapters =
        book.chapters?.map { chapter in
          TVBookDetailsView.ChapterItem(
            id: chapter.id,
            title: chapter.title,
            start: chapter.start,
            end: chapter.end
          )
        } ?? []
    } catch {
      AppLogger.general.error("Failed to load book: \(error.localizedDescription)")
    }

    isLoading = false
  }
}
