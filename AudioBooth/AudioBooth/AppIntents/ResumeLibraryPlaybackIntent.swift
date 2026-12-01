import API
import AppIntents
import Foundation

struct ResumeLibraryPlaybackIntent: AudioPlaybackIntent {
  static let title: LocalizedStringResource = "Resume last played in library"
  static let description = IntentDescription("Resumes the last item played in a specific library.")
  static let openAppWhenRun = false

  static var parameterSummary: some ParameterSummary {
    Summary("Resume last played in \(\.$library)")
  }

  @Parameter(title: "Library")
  var library: ResumeLibraryEntity

  init() {}

  func perform() async throws -> some IntentResult {
    try await PlayerManager.shared.resumeLastPlayed(in: library.id)
    return .result()
  }
}

enum ResumePlaybackError: Error, CustomLocalizedStringResourceConvertible {
  case nothingPlayed
  case couldNotStart

  var localizedStringResource: LocalizedStringResource {
    switch self {
    case .nothingPlayed: "Nothing played in this library yet."
    case .couldNotStart: "Couldn't start playback."
    }
  }
}

struct ResumeLibraryEntity: AppEntity, Identifiable {
  let id: String
  let name: String

  static var typeDisplayRepresentation: TypeDisplayRepresentation = "Library"
  static var defaultQuery = ResumeLibraryQuery()

  var displayRepresentation: DisplayRepresentation {
    DisplayRepresentation(title: "\(name)")
  }

  init(id: String, name: String) {
    self.id = id
    self.name = name
  }

  init(library: Library) {
    self.init(id: library.id, name: library.name)
  }
}

struct ResumeLibraryQuery: EntityQuery {
  func entities(for identifiers: [String]) async throws -> [ResumeLibraryEntity] {
    let libraries = await Audiobookshelf.shared.libraries.libraries
    return
      libraries
      .filter { identifiers.contains($0.id) }
      .map(ResumeLibraryEntity.init(library:))
  }

  func suggestedEntities() async throws -> [ResumeLibraryEntity] {
    let libraries = await Audiobookshelf.shared.libraries.libraries
    return libraries.map(ResumeLibraryEntity.init(library:))
  }
}
