import AppIntents
import Foundation

struct GetNowPlayingIntent: AppIntent {
  static let title: LocalizedStringResource = "Get now playing"
  static let description = IntentDescription(
    "Returns the title, author, and current chapter of the item loaded in the player."
  )
  static let openAppWhenRun = false

  func perform() async throws -> some IntentResult & ReturnsValue<NowPlayingEntity?> {
    let nowPlaying = await MainActor.run {
      PlayerManager.shared.current.map { currentPlayer in
        NowPlayingEntity(
          title: currentPlayer.title,
          author: currentPlayer.author,
          chapter: currentPlayer.chapters?.current?.title
        )
      }
    }

    return .result(value: nowPlaying)
  }
}

struct NowPlayingEntity: TransientAppEntity {
  static var typeDisplayRepresentation: TypeDisplayRepresentation = "Now Playing"

  @Property(title: "Title")
  var title: String

  @Property(title: "Author")
  var author: String?

  @Property(title: "Chapter")
  var chapter: String?

  var displayRepresentation: DisplayRepresentation {
    let details = [author, chapter].compactMap { $0 }.joined(separator: " · ")
    return DisplayRepresentation(
      title: "\(title)",
      subtitle: details.isEmpty ? nil : "\(details)"
    )
  }

  init() {
    title = ""
  }

  init(title: String, author: String?, chapter: String?) {
    self.title = title
    self.author = author
    self.chapter = chapter
  }
}
