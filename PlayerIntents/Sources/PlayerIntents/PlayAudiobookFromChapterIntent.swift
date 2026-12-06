import AppIntents
import Foundation
import Models

@available(iOS 18.0, macOS 15.0, watchOS 11.0, tvOS 18.0, visionOS 2.0, *)
public struct PlayAudiobookFromChapterIntent: AudioPlaybackIntent {
  public static let title: LocalizedStringResource = "Play audiobook from chapter"
  public static let description = IntentDescription("Plays a specific audiobook starting at a chapter.")
  public static let openAppWhenRun = false

  @Dependency
  private var playerManager: PlayerManagerProtocol

  @Parameter(title: "Audiobook", optionsProvider: AudiobookEntityOptionsProvider())
  public var target: AudiobookEntity

  @Parameter(title: "Chapter", default: 1, inclusiveRange: (1, 9999))
  public var chapter: Int

  public static var parameterSummary: some ParameterSummary {
    Summary("Play \(\.$target) from chapter \(\.$chapter)")
  }

  public init() {}

  public func perform() async throws -> some IntentResult {
    let bookID = target.id
    let chapter = chapter

    let startTime = try await MainActor.run {
      guard let book = try? LocalBook.fetch(bookID: bookID) else {
        throw PlayAudiobookFromChapterError.audiobookNotFound
      }

      let chapters = book.orderedChapters
      guard !chapters.isEmpty else {
        throw PlayAudiobookFromChapterError.noChapters
      }

      guard chapter >= 1, chapter <= chapters.count else {
        throw PlayAudiobookFromChapterError.chapterOutOfRange(max: chapters.count)
      }

      return chapters[chapter - 1].start
    }

    await playerManager.play(bookID, at: startTime)
    return .result()
  }
}

enum PlayAudiobookFromChapterError: Error, CustomLocalizedStringResourceConvertible {
  case audiobookNotFound
  case noChapters
  case chapterOutOfRange(max: Int)

  var localizedStringResource: LocalizedStringResource {
    switch self {
    case .audiobookNotFound: "This audiobook could not be found."
    case .noChapters: "This audiobook does not have chapters."
    case .chapterOutOfRange(let max): "Chapter must be between 1 and \(max)."
    }
  }
}
