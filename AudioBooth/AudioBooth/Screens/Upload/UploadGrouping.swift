import API
import Foundation

/// Groups picked files into library items, following the web client's `UploadHelper.ts`:
/// files are grouped by directory, and title / series / author come from the folder names
/// (`Author/Series/Title/file.mp3`). Loose audio files picked without a folder each become their own book.
enum UploadGrouping {
  enum FileKind {
    case audio, ebook, image, info, text, metadata
  }

  /// Same extension lists as the web client (`src/lib/fileUtils.ts`).
  static let supportedExtensions: [FileKind: Set<String>] = [
    .image: ["png", "jpg", "jpeg", "webp"],
    .audio: [
      "m4b", "mp3", "m4a", "flac", "opus", "ogg", "oga", "mp4", "aac", "wma", "aiff", "aif", "wav", "webm",
      "webma", "mka", "awb", "caf", "mpeg", "mpg",
    ],
    .ebook: ["epub", "pdf", "mobi", "azw3", "cbr", "cbz"],
    .info: ["nfo"],
    .text: ["txt"],
    .metadata: ["opf", "abs", "xml", "json"],
  ]

  /// A file plus its path relative to what the user picked, e.g. `Author/Title/01.mp3`.
  struct PickedFile {
    let file: UploadFile
    let relativePath: String
  }

  struct Group {
    var title: String
    var author: String
    var series: String
    /// Audio (and, for book libraries, ebook) files, followed by covers and other extras.
    var files: [UploadFile]
    /// Position in the series, parsed from folder names like `Vol. 1 - Title`.
    var sequence = ""
  }

  struct Result {
    var groups: [Group]
    var ignoredFiles: [String]
  }

  static func kind(of filename: String) -> FileKind? {
    let ext = (filename as NSString).pathExtension.lowercased()
    guard !ext.isEmpty else { return nil }
    return supportedExtensions.first(where: { $0.value.contains(ext) })?.key
  }

  static func group(_ files: [PickedFile], mediaType: Library.MediaType) -> Result {
    var ignored: [String] = []
    var others: [(PickedFile, String)] = []
    var itemFiles: [String: [PickedFile]] = [:]
    var order: [String] = []

    for picked in files {
      guard let kind = kind(of: picked.file.filename) else {
        ignored.append(picked.relativePath)
        continue
      }

      let directory = parentDirectory(of: picked.relativePath)
      if kind == .audio || (kind == .ebook && mediaType == .book) {
        if itemFiles[directory] == nil { order.append(directory) }
        itemFiles[directory, default: []].append(picked)
      } else {
        others.append((picked, directory))
      }
    }

    // Extras (covers, .nfo, .opf…) join the item whose folder contains them; the rest are ignored.
    var extras: [String: [PickedFile]] = [:]
    for (picked, directory) in others {
      if let owner = order.first(where: { directory.hasPrefix($0) }) {
        extras[owner, default: []].append(picked)
      } else {
        ignored.append(picked.relativePath)
      }
    }

    // Loose audio files with nothing else: one book per file, titled after the file.
    if let loose = itemFiles[""], others.isEmpty, mediaType == .book,
      loose.allSatisfy({ kind(of: $0.file.filename) == .audio })
    {
      let groups = loose.map { picked in
        Group(
          title: ((picked.file.filename as NSString).deletingPathExtension),
          author: "",
          series: "",
          files: [picked.file]
        )
      }
      return Result(groups: groups, ignoredFiles: ignored)
    }

    let groups = order.map { directory -> Group in
      let primary = itemFiles[directory] ?? []
      var group = metadata(for: directory, firstFile: primary.first, mediaType: mediaType)
      group.files = primary.map(\.file) + (extras[directory] ?? []).map(\.file)
      return group
    }
    return Result(groups: groups, ignoredFiles: ignored)
  }

  private static func parentDirectory(of path: String) -> String {
    let parent = (path as NSString).deletingLastPathComponent
    return parent == "." ? "" : parent
  }

  private static func metadata(for directory: String, firstFile: PickedFile?, mediaType: Library.MediaType) -> Group {
    var dirs = directory.split(separator: "/").map(String.init).filter { !$0.isEmpty && $0 != "." }
    let fallbackTitle = firstFile.map { ($0.file.filename as NSString).deletingPathExtension } ?? ""

    guard !dirs.isEmpty else {
      return Group(title: fallbackTitle, author: "", series: "", files: [])
    }

    if mediaType == .podcast {
      return Group(title: dirs.count > 1 ? dirs[1] : dirs[0], author: "", series: "", files: [])
    }

    var title = dirs.removeLast()
    let series = dirs.count > 1 ? dirs.removeLast() : ""
    let author = dirs.popLast() ?? ""

    // Like the server, only title folders inside a series folder carry a sequence.
    var sequence = ""
    if !series.isEmpty, let parsed = splitSequence(from: title) {
      title = parsed.title
      sequence = parsed.sequence
    }
    return Group(title: title, author: author, series: series, files: [], sequence: sequence)
  }
}

// MARK: - Series sequence

extension UploadGrouping {
  /// The upload API has no sequence field, but the server's scanner reads it from the title folder
  /// when the item sits in a series folder (`server/utils/scandir.js`, `getSequence`). These helpers
  /// follow the same rules so the folder we create is parsed back into the intended title and sequence.
  private static let sequencePattern =
    #/^(?<label>vol\.? |volume |book )?(?<sequence>\d{0,3}(?:\.\d{1,2})?)(?<dot>\.?)(?: (?<suffix>.*))?$/#
    .ignoresCase()

  /// Whether the server will recognize `sequence` (up to three digits, optionally two decimals).
  static func isValidSequence(_ sequence: String) -> Bool {
    (try? #/^\d{1,3}(?:\.\d{1,2})?$/#.wholeMatch(in: sequence)) != nil
  }

  /// Title folder name that the server parses back into `title` and `sequence`.
  static func folderTitle(title: String, sequence: String) -> String {
    sequence.isEmpty ? title : "Vol. \(sequence) - \(title)"
  }

  /// Splits `Vol. 1 - Title`, `1 - Title` or `1. Title` into title and sequence, as the server does.
  static func splitSequence(from folderName: String) -> (title: String, sequence: String)? {
    var parts = folderName.components(separatedBy: " - ")
    for (index, part) in parts.enumerated() {
      guard let match = try? sequencePattern.wholeMatch(in: part) else { continue }
      let sequence = String(match.output.sequence)
      let suffix = match.output.suffix.map(String.init)
      // Same exception as the server: "101 Dalmatians" is a title, "101. Dalmatians" is not.
      if suffix != nil, match.output.label == nil, match.output.dot.isEmpty { continue }
      guard !sequence.isEmpty else { continue }

      if let suffix, !suffix.isEmpty {
        parts[index] = suffix
      } else {
        parts.remove(at: index)
      }
      let title = parts.joined(separator: " - ").trimmingCharacters(in: .whitespaces)
      return title.isEmpty ? nil : (title, sequence)
    }
    return nil
  }
}
