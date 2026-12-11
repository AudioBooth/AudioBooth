import Foundation
import Models
import ReadiumShared

enum OverlayTranscript {
  static func cues(bookID: String) async -> [TranscriptCue]? {
    guard let book = try? LocalBook.fetch(bookID: bookID),
      !book.tracks.isEmpty,
      let ebookURL = book.ebookLocalPath,
      ebookURL.pathExtension.lowercased() == "epub"
    else {
      return nil
    }

    let tracks = book.orderedTracks
    let duration = book.duration

    guard let publication = try? await EbookPublicationLoader().open(at: ebookURL),
      publication.hasGuidedNavigation,
      let timeline = await MediaOverlayTimeline.load(from: publication, tracks: tracks)
    else {
      return nil
    }

    let texts = await texts(of: timeline.overlay, in: publication)
    let ends = timeline.order.dropFirst().map { timeline.starts[$0] } + [duration]

    var cues: [TranscriptCue] = []
    for (index, end) in zip(timeline.order, ends) {
      guard let text = texts[index], !text.isEmpty else { continue }

      let start = timeline.starts[index]
      cues.append(TranscriptCue(id: cues.count, start: start, end: max(start, end), text: text))
    }

    return cues
  }

  @concurrent
  private nonisolated static func texts(of overlay: MediaOverlay, in publication: Publication) async -> [Int: String] {
    let factory = DefaultXMLDocumentFactory()
    let resources = Dictionary(grouping: overlay.clips.indices) { overlay.clips[$0].text.href.string }

    var texts: [Int: String] = [:]
    for indices in resources.values {
      let href = overlay.clips[indices[0]].text.href
      guard case .success(let data) = await publication.get(href)?.read(),
        let document = try? factory.open(data: data, namespaces: [])
      else {
        continue
      }

      let fragments = Set(indices.map { overlay.clips[$0].fragment })
      var textsByID: [String: String] = [:]
      for element in document.all("//*[@id]") {
        guard let id = element.attribute(named: "id"), fragments.contains(id), textsByID[id] == nil else { continue }
        textsByID[id] = (element.textContent ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
      }

      for index in indices {
        texts[index] = textsByID[overlay.clips[index].fragment]
      }
    }

    return texts
  }
}
