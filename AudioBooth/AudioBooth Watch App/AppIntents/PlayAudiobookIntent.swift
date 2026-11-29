import AppIntents
import Foundation

struct PlayAudiobookIntent: AudioPlaybackIntent {
  static let title: LocalizedStringResource = "Play audiobook"
  static let description = IntentDescription("Plays a specific audiobook downloaded on Apple Watch.")
  static let openAppWhenRun = false

  @Parameter(title: "Audiobook", optionsProvider: AudiobookEntityOptionsProvider())
  var target: AudiobookEntity

  static var parameterSummary: some ParameterSummary {
    Summary("Play \(\.$target)")
  }

  func perform() async throws -> some IntentResult {
    try await MainActor.run {
      guard let book = AudiobookEntity.downloadedBooks.first(where: { $0.id == target.id }) else {
        throw AppIntentError.audiobookNotOnWatch
      }

      let player: BookPlayerModel
      if let current = PlayerManager.shared.current as? BookPlayerModel, current.bookID == book.id {
        player = current
      } else {
        player = BookPlayerModel(book: book)
        PlayerManager.shared.activate(player)
      }

      if !player.isPlaying {
        player.togglePlayback()
      }
    }

    return .result()
  }
}

struct AudiobookEntity: AppEntity {
  struct Query: EntityStringQuery, EnumerableEntityQuery {
    func allEntities() async throws -> [AudiobookEntity] {
      await AudiobookEntity.entities(matching: nil)
    }

    func entities(for identifiers: [String]) async throws -> [AudiobookEntity] {
      await AudiobookEntity.entities(matching: nil).filter { identifiers.contains($0.id) }
    }

    func entities(matching string: String) async throws -> [AudiobookEntity] {
      await AudiobookEntity.entities(matching: string)
    }

    func suggestedEntities() async throws -> [AudiobookEntity] {
      await AudiobookEntity.entities(matching: nil)
    }
  }

  static let typeDisplayRepresentation: TypeDisplayRepresentation = "Audiobook"
  static let defaultQuery = Query()

  let id: String
  let title: String
  let author: String?

  var displayRepresentation: DisplayRepresentation {
    DisplayRepresentation(
      title: "\(title)",
      subtitle: author.map { "\($0)" }
    )
  }

  static var downloadedBooks: [WatchBook] {
    LocalBookStorage.shared.books.filter { $0.podcastID == nil && $0.isDownloaded }
  }

  private static func entities(matching query: String?) async -> [AudiobookEntity] {
    await MainActor.run {
      let query = query?.lowercased() ?? ""
      return
        downloadedBooks
        .filter { book in
          query.isEmpty
            || book.title.lowercased().contains(query)
            || book.authorName?.lowercased().contains(query) == true
        }
        .map { AudiobookEntity(id: $0.id, title: $0.title, author: $0.authorName) }
    }
  }
}

struct AudiobookEntityOptionsProvider: DynamicOptionsProvider {
  func results() async throws -> [AudiobookEntity] {
    try await AudiobookEntity.Query().suggestedEntities()
  }
}
