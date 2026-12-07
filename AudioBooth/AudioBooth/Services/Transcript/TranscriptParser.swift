import Foundation

nonisolated enum TranscriptParser {
  struct File: Sendable {
    let data: Data
    let startOffset: TimeInterval
  }

  @concurrent
  static func parse(_ files: [File]) async -> [TranscriptCue] {
    let cues = files.flatMap { file in
      blocks(in: text(from: file.data)).compactMap { cue(from: $0, offset: file.startOffset) }
    }

    return cues.sorted { $0.start < $1.start }.enumerated().map { index, cue in
      TranscriptCue(id: index, start: cue.start, end: cue.end, text: cue.text, marks: cue.marks)
    }
  }

  private static func text(from data: Data) -> String {
    String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) ?? ""
  }

  private static func blocks(in contents: String) -> [ArraySlice<Substring>] {
    contents.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
      .split(whereSeparator: { $0.allSatisfy(\.isWhitespace) })
  }

  private static func cue(from block: ArraySlice<Substring>, offset: TimeInterval) -> TranscriptCue? {
    guard let timingIndex = block.firstIndex(where: { $0.contains("-->") }),
      let timing = timing(from: block[timingIndex])
    else { return nil }

    let parsed = content(of: block[(timingIndex + 1)...])
    guard !parsed.text.isEmpty else { return nil }

    return TranscriptCue(
      id: 0,
      start: timing.start + offset,
      end: timing.end + offset,
      text: parsed.text,
      marks: parsed.marks.map { TranscriptCue.Mark(offset: $0.offset, time: $0.time + offset) }
    )
  }

  private static func timing(from line: Substring) -> (start: TimeInterval, end: TimeInterval)? {
    let parts = line.components(separatedBy: "-->")
    guard parts.count == 2,
      let start = timestamp(parts[0]),
      let endToken = parts[1].split(separator: " ").first,
      let end = timestamp(String(endToken)),
      end >= start
    else { return nil }

    return (start, end)
  }

  private static func timestamp(_ raw: String) -> TimeInterval? {
    let components = raw.trimmingCharacters(in: .whitespaces)
      .replacingOccurrences(of: ",", with: ".")
      .split(separator: ":")

    guard (2...3).contains(components.count) else { return nil }

    var seconds: TimeInterval = 0
    for component in components {
      guard let value = TimeInterval(component) else { return nil }
      seconds = seconds * 60 + value
    }

    return seconds
  }

  private static func content(of lines: ArraySlice<Substring>) -> (text: String, marks: [TranscriptCue.Mark]) {
    var text = ""
    var marks: [TranscriptCue.Mark] = []
    var segment = ""
    var tag: String?

    func flush() {
      text += decodeEntities(segment)
      segment = ""
    }

    for (index, line) in lines.enumerated() {
      if let unclosed = tag {
        segment.append("<" + unclosed)
        tag = nil
      }

      if index > 0 {
        segment.append(" ")
      }

      for character in line {
        if tag != nil {
          if character == ">" {
            if let tag, let time = timestamp(tag) {
              flush()
              marks.append(TranscriptCue.Mark(offset: text.count, time: time))
            }
            tag = nil
          } else {
            tag?.append(character)
          }
        } else if character == "<" {
          tag = ""
        } else {
          segment.append(character)
        }
      }
    }

    if let unclosed = tag {
      segment.append("<" + unclosed)
    }

    flush()

    let leading = text.prefix(while: \.isWhitespace).count
    let trimmed = text.trimmingCharacters(in: .whitespaces)
    let shifted = marks.map {
      TranscriptCue.Mark(offset: min(max($0.offset - leading, 0), trimmed.count), time: $0.time)
    }

    return (trimmed, shifted)
  }

  private static func decodeEntities(_ text: String) -> String {
    text
      .replacingOccurrences(of: "&nbsp;", with: " ")
      .replacingOccurrences(of: "&lt;", with: "<")
      .replacingOccurrences(of: "&gt;", with: ">")
      .replacingOccurrences(of: "&quot;", with: "\"")
      .replacingOccurrences(of: "&#39;", with: "'")
      .replacingOccurrences(of: "&amp;", with: "&")
  }
}
