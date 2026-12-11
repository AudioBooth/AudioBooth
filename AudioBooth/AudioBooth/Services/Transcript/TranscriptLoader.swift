import API
import Foundation
import Logging
import Models

enum TranscriptLoader {
  typealias Match = (track: AudioTrack, file: Book.LibraryFile)

  static let extensions: Set<String> = [".vtt", ".srt"]

  static func cached(itemID: String, episodeID: String?) async -> [TranscriptCue]? {
    if let cues = await TranscriptCache.read(key: episodeID ?? itemID) {
      return cues
    }

    guard episodeID == nil else { return nil }
    return await TranscriptCache.read(key: overlayKey(bookID: itemID))
  }

  static func load(itemID: String, episodeID: String?) async -> [TranscriptCue]? {
    if let cues = await downloadedCues(itemID: itemID, episodeID: episodeID) {
      return cues
    }

    let cues = await serverCues(itemID: itemID, episodeID: episodeID)
    guard episodeID == nil, cues?.isEmpty != false else { return cues }
    return await overlayCues(bookID: itemID) ?? cues
  }

  static func matches(for tracks: [AudioTrack], in libraryFiles: [Book.LibraryFile]?, allowsFallback: Bool) -> [Match] {
    let files = (libraryFiles ?? []).filter { extensions.contains($0.metadata.ext.lowercased()) }
    let matches = tracks.compactMap { track in match(for: track, in: files).map { (track, $0) } }

    if matches.isEmpty, allowsFallback, files.count == 1, let track = tracks.first {
      return [(track, files[0])]
    }

    return matches
  }

  private static func serverCues(itemID: String, episodeID: String?) async -> [TranscriptCue]? {
    let key = episodeID ?? itemID

    do {
      let cues = try await fetchCues(itemID: itemID, episodeID: episodeID)
      await TranscriptCache.write(cues, key: key)
      return cues
    } catch {
      AppLogger.player.error("Failed to load transcript for \(key): \(error)")
      return await TranscriptCache.read(key: key)
    }
  }

  private static func overlayCues(bookID: String) async -> [TranscriptCue]? {
    let key = overlayKey(bookID: bookID)
    if let cues = await TranscriptCache.read(key: key) {
      return cues
    }

    guard let cues = await OverlayTranscript.cues(bookID: bookID) else { return nil }
    await TranscriptCache.write(cues, key: key)
    return cues
  }

  private static func overlayKey(bookID: String) -> String {
    "\(bookID).overlay"
  }

  private static func downloadedCues(itemID: String, episodeID: String?) async -> [TranscriptCue]? {
    let tracks: [Track]
    if let episodeID {
      tracks = [(try? LocalEpisode.fetch(episodeID: episodeID))?.track].compactMap { $0 }
    } else {
      tracks = (try? LocalBook.fetch(bookID: itemID))?.tracks ?? []
    }

    let files = tracks.compactMap { track -> TranscriptParser.File? in
      guard let url = downloadedTranscript(for: track), let data = try? Data(contentsOf: url) else { return nil }
      return TranscriptParser.File(data: data, startOffset: track.startOffset)
    }

    guard !files.isEmpty else { return nil }
    return await TranscriptParser.parse(files)
  }

  private static func downloadedTranscript(for track: Track) -> URL? {
    guard let base = track.localPath?.deletingPathExtension() else { return nil }

    return
      extensions
      .map { base.appendingPathExtension(String($0.dropFirst())) }
      .first { FileManager.default.fileExists(atPath: $0.path) }
  }

  private static func fetchCues(itemID: String, episodeID: String?) async throws -> [TranscriptCue] {
    let matches: [Match]

    if let episodeID {
      let podcast = try await Audiobookshelf.shared.podcasts.fetch(id: itemID)
      let track = podcast.media.episodes?.first(where: { $0.id == episodeID })?.audioTrack
      matches = self.matches(for: [track].compactMap { $0 }, in: podcast.libraryFiles, allowsFallback: false)
    } else {
      let book = try await Audiobookshelf.shared.books.fetch(id: itemID)
      matches = self.matches(for: book.tracks ?? [], in: book.libraryFiles, allowsFallback: true)
    }

    var files: [TranscriptParser.File] = []
    for match in matches {
      let data = try await Audiobookshelf.shared.misc.fetchLibraryFile(itemID: itemID, ino: match.file.ino)
      files.append(TranscriptParser.File(data: data, startOffset: match.track.startOffset))
    }

    let cues = await TranscriptParser.parse(files)
    AppLogger.player.info("Loaded \(cues.count) transcript cues from \(files.count) file(s) for \(episodeID ?? itemID)")
    return cues
  }

  private static func match(for track: AudioTrack, in files: [Book.LibraryFile]) -> Book.LibraryFile? {
    guard let path = track.metadata?.relPath ?? track.metadata?.filename else { return nil }

    let name = stem(path).lowercased()
    let names = files.map { stem($0.metadata.relPath).lowercased() }

    let index = names.firstIndex(of: name) ?? names.firstIndex { $0.hasPrefix(name + ".") }
    return index.map { files[$0] }
  }

  private static func stem(_ path: String) -> String {
    (path as NSString).deletingPathExtension
  }
}

nonisolated private enum TranscriptCache {
  private static var directory: URL {
    URL.cachesDirectory.appending(path: "Transcripts", directoryHint: .isDirectory)
  }

  @concurrent
  static func read(key: String) async -> [TranscriptCue]? {
    guard let data = try? Data(contentsOf: directory.appending(path: "\(key).json")) else { return nil }
    return try? JSONDecoder().decode([TranscriptCue].self, from: data)
  }

  @concurrent
  static func write(_ cues: [TranscriptCue], key: String) async {
    let url = directory.appending(path: "\(key).json")

    guard !cues.isEmpty, let data = try? JSONEncoder().encode(cues) else {
      try? FileManager.default.removeItem(at: url)
      return
    }

    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try? data.write(to: url, options: .atomic)
  }
}
