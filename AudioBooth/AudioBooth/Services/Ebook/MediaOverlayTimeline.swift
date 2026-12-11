import Foundation
import Models
import ReadiumShared

nonisolated struct MediaOverlayTimeline: Sendable {
  private static let secondsPastTrackEndTolerated: TimeInterval = 2

  let overlay: MediaOverlay
  let starts: [TimeInterval]
  let order: [Int]

  init?(overlay: MediaOverlay, tracks: [Track]) {
    guard overlay.audioFiles.count == tracks.count else { return nil }

    let spans = tracks.map { (start: $0.startOffset, duration: $0.duration) }
    let spansByAudio = Dictionary(uniqueKeysWithValues: zip(overlay.audioFiles.map(\.string), spans))

    var starts: [TimeInterval] = []
    for clip in overlay.clips {
      guard let span = spansByAudio[clip.audio.string],
        clip.begin <= span.duration + Self.secondsPastTrackEndTolerated
      else {
        return nil
      }
      starts.append(span.start + clip.begin)
    }

    self.overlay = overlay
    self.starts = starts
    self.order = starts.indices.sorted { starts[$0] < starts[$1] }
  }

  static func load(from publication: Publication, tracks: [Track]) async -> MediaOverlayTimeline? {
    guard let overlay = await MediaOverlay.load(from: publication) else { return nil }
    return MediaOverlayTimeline(overlay: overlay, tracks: tracks)
  }

  func clipIndex(at time: TimeInterval) -> Int? {
    var low = 0
    var high = order.count

    while low < high {
      let middle = (low + high) / 2
      if starts[order[middle]] <= time {
        low = middle + 1
      } else {
        high = middle
      }
    }

    return low > 0 ? order[low - 1] : order.first
  }
}
