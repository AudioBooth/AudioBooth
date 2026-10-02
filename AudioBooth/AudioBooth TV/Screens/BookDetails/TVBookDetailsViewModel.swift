import API
import Combine
import Foundation
import Logging
import Models
import UIKit

final class TVBookDetailsViewModel: TVBookDetailsView.Model {
  private let audiobookshelf = Audiobookshelf.shared
  private let playerManager = TVPlayerManager.shared
  private let bookID: String
  private var book: Book?

  init(bookID: String) {
    self.bookID = bookID
    super.init()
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
      descriptionParagraphs = Self.makeDescriptionParagraphs(from: book.description ?? book.descriptionPlain)
      duration = book.duration

      if let mediaProgress = try? await audiobookshelf.progress.fetch(bookID: bookID) {
        progress = mediaProgress.progress
        currentTime = mediaProgress.currentTime
      }

      seriesName = book.series?.first.map { series in
        series.sequence.isEmpty ? series.name : "\(series.name) #\(series.sequence)"
      }

      chapters = (book.chapters ?? []).map {
        TVBookDetailsView.ChapterItem(id: $0.id, title: $0.title, start: $0.start, end: $0.end)
      }
    } catch {
      AppLogger.general.error("Failed to load book: \(error.localizedDescription)")
    }

    isLoading = false
  }

  private static func makeDescriptionParagraphs(from text: String?) -> [AttributedString] {
    guard let text, !text.isEmpty else { return [] }
    guard
      let nsAttributed = try? NSAttributedString(
        data: Data(text.utf8),
        options: [
          .documentType: NSAttributedString.DocumentType.html,
          .characterEncoding: String.Encoding.utf8.rawValue,
        ],
        documentAttributes: nil
      )
    else {
      return text.components(separatedBy: .newlines)
        .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        .map { AttributedString($0) }
    }
    let mutable = NSMutableAttributedString(attributedString: nsAttributed)
    let fullRange = NSRange(location: 0, length: mutable.length)
    let baseFont = UIFont.preferredFont(forTextStyle: .body)
    mutable.enumerateAttribute(.font, in: fullRange) { value, range, _ in
      let traits = (value as? UIFont)?.fontDescriptor.symbolicTraits ?? []
      let descriptor = baseFont.fontDescriptor.withSymbolicTraits(traits) ?? baseFont.fontDescriptor
      mutable.addAttribute(.font, value: UIFont(descriptor: descriptor, size: baseFont.pointSize), range: range)
    }
    mutable.removeAttribute(.foregroundColor, range: fullRange)
    mutable.removeAttribute(.backgroundColor, range: fullRange)

    var paragraphs: [AttributedString] = []
    (mutable.string as NSString).enumerateSubstrings(in: fullRange, options: .byParagraphs) { substring, range, _, _ in
      guard let substring, !substring.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
      paragraphs.append(AttributedString(mutable.attributedSubstring(from: range)))
    }
    return paragraphs
  }
}
