import API
import Foundation
import Logging
import Nuke
import TVServices
import UIKit

final class TVTopShelfManager {
  static let shared = TVTopShelfManager()

  private static let sectionIDs = [TopShelfSnapshot.continueListeningID, "continue-series", "discover"]
  private static let maxItemsPerSection = 10

  private init() {}

  func update(with sections: [Personalized.Section]) async {
    var covers: [(id: String, url: URL)] = []

    let snapshotSections = Self.sectionIDs.compactMap { sectionID -> TopShelfSnapshot.Section? in
      guard
        let section = sections.first(where: { $0.id == sectionID }),
        case .books(let allBooks) = section.entities
      else { return nil }

      let books = allBooks.filter { $0.mediaType.contains(.audiobook) }.prefix(Self.maxItemsPerSection)
      guard !books.isEmpty else { return nil }

      covers += books.compactMap { book in book.coverURL().map { (id: book.id, url: $0) } }
      return TopShelfSnapshot.Section(
        id: sectionID,
        title: section.label,
        items: books.map { TopShelfSnapshot.Item(id: $0.id, title: $0.title) }
      )
    }

    await withTaskGroup(of: Void.self) { group in
      for cover in covers {
        group.addTask { await self.saveCover(id: cover.id, url: cover.url) }
      }
    }

    save(TopShelfSnapshot(sections: snapshotSections))
  }

  func moveToFront(id: String, title: String, coverURL: URL?) async {
    var snapshot = TopShelfSnapshot.load() ?? TopShelfSnapshot(sections: [])
    let item = TopShelfSnapshot.Item(id: id, title: title)

    if let index = snapshot.sections.firstIndex(where: { $0.id == TopShelfSnapshot.continueListeningID }) {
      guard snapshot.sections[index].items.first?.id != id else { return }
      snapshot.sections[index].items.removeAll { $0.id == id }
      snapshot.sections[index].items.insert(item, at: 0)
      snapshot.sections[index].items = Array(snapshot.sections[index].items.prefix(Self.maxItemsPerSection))
    } else {
      let section = TopShelfSnapshot.Section(
        id: TopShelfSnapshot.continueListeningID,
        title: String(localized: "Continue Listening"),
        items: [item]
      )
      snapshot.sections.insert(section, at: 0)
    }

    if let coverURL {
      await saveCover(id: id, url: coverURL)
    }
    save(snapshot)
  }

  func clear() {
    if let directoryURL = TopShelfSnapshot.directoryURL {
      try? FileManager.default.removeItem(at: directoryURL)
    }
    TVTopShelfContentProvider.topShelfContentDidChange()
  }

  private func save(_ snapshot: TopShelfSnapshot) {
    do {
      try snapshot.save()
      removeUnusedCovers(keeping: Set(snapshot.sections.flatMap { $0.items.map(\.id) }))
      TVTopShelfContentProvider.topShelfContentDidChange()
    } catch {
      AppLogger.general.error("Failed to save top shelf: \(error.localizedDescription)")
    }
  }

  private func saveCover(id: String, url: URL) async {
    guard let fileURL = TopShelfSnapshot.imageURL(for: id) else { return }
    let request = ImageRequest(url: url, processors: [.resize(width: 600)])
    guard let image = try? await ImagePipeline.shared.image(for: request) else { return }
    await Self.write(image, to: fileURL)
  }

  @concurrent
  nonisolated private static func write(_ image: UIImage, to fileURL: URL) async {
    try? FileManager.default.createDirectory(
      at: fileURL.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    try? image.jpegData(compressionQuality: 0.8)?.write(to: fileURL, options: .atomic)
  }

  private func removeUnusedCovers(keeping ids: Set<String>) {
    guard
      let directoryURL = TopShelfSnapshot.directoryURL,
      let files = try? FileManager.default.contentsOfDirectory(at: directoryURL, includingPropertiesForKeys: nil)
    else { return }

    for file in files where file.pathExtension == "jpg" && !ids.contains(file.deletingPathExtension().lastPathComponent)
    {
      try? FileManager.default.removeItem(at: file)
    }
  }
}
