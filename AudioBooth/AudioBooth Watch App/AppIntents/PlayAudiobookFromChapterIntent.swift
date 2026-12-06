import AppIntents
import Foundation

struct PlayAudiobookFromChapterIntent: AudioPlaybackIntent {
  static let title: LocalizedStringResource = "Play audiobook from chapter"
  static let description = IntentDescription("Plays a specific downloaded audiobook starting at a chapter.")
  static let openAppWhenRun = false

  @Parameter(title: "Audiobook", optionsProvider: AudiobookEntityOptionsProvider())
  var target: AudiobookEntity

  @Parameter(title: "Chapter", default: 1, inclusiveRange: (1, 9999))
  var chapter: Int

  static var parameterSummary: some ParameterSummary {
    Summary("Play \(\.$target) from chapter \(\.$chapter)")
  }

  func perform() async throws -> some IntentResult {
    let bookID = target.id
    let chapter = chapter

    try await MainActor.run {
      guard let book = AudiobookEntity.downloadedBooks.first(where: { $0.id == bookID }) else {
        throw AppIntentError.audiobookNotOnWatch
      }

      let current = PlayerManager.shared.current as? BookPlayerModel
      let existing = current?.bookID == book.id ? current : nil

      let chapterCount = (existing?.book ?? book).chapters.count
      guard chapterCount > 0 else {
        throw AppIntentError.noChapters
      }

      guard chapter >= 1, chapter <= chapterCount else {
        throw AppIntentError.chapterOutOfRange(max: chapterCount)
      }

      let player: BookPlayerModel
      if let existing {
        player = existing
      } else {
        player = BookPlayerModel(book: book)
        PlayerManager.shared.activate(player)
      }

      player.seekToChapter(at: chapter - 1)

      if !player.isPlaying {
        player.togglePlayback()
      }
    }

    return .result()
  }
}
