import Foundation

nonisolated struct TranscriptCue: Identifiable, Equatable, Codable, Sendable {
  struct Mark: Equatable, Codable, Sendable {
    let offset: Int
    let time: TimeInterval
  }

  let id: Int
  let start: TimeInterval
  let end: TimeInterval
  let text: String
  var marks: [Mark] = []

  func progress(at time: TimeInterval) -> Double {
    let length = Double(text.count)
    guard length > 0 else { return 1 }

    let points =
      [(offset: 0.0, time: start)]
      + marks.map { (offset: Double($0.offset), time: $0.time) }
      + [(offset: length, time: end)]

    guard let next = points.firstIndex(where: { $0.time > time }) else { return 1 }
    guard next > 0 else { return 0 }

    let from = points[next - 1]
    let to = points[next]
    let fraction = (time - from.time) / (to.time - from.time)
    let offset = from.offset + (to.offset - from.offset) * fraction

    return min(max(offset / length, 0), 1)
  }
}

nonisolated extension Array where Element == TranscriptCue {
  func index(for time: TimeInterval) -> Int? {
    var low = 0
    var high = count

    while low < high {
      let middle = (low + high) / 2
      if self[middle].start <= time {
        low = middle + 1
      } else {
        high = middle
      }
    }

    return low > 0 ? low - 1 : nil
  }
}
