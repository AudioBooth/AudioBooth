import AppIntents
import Foundation

struct PlayPodcastEpisodeIntent: AudioPlaybackIntent {
  static let title: LocalizedStringResource = "Play podcast episode"
  static let description = IntentDescription("Plays a specific podcast episode, optionally from a given time.")
  static let openAppWhenRun = false

  static var parameterSummary: some ParameterSummary {
    Summary("Play episode \(\.$episodeID) of podcast \(\.$podcastID)") {
      \.$startTime
    }
  }

  @Parameter(title: "Episode ID")
  var episodeID: String

  @Parameter(title: "Podcast ID", description: "The library item ID of the podcast.")
  var podcastID: String

  @Parameter(
    title: "Start Time",
    description: "Position in seconds. Leave empty to resume where you left off.",
    controlStyle: .field,
    inclusiveRange: (0, 86400)
  )
  var startTime: Double?

  init() {}

  func perform() async throws -> some IntentResult {
    try await PlayerManager.shared.play(episodeID: episodeID, podcastID: podcastID, at: startTime)
    return .result()
  }
}
