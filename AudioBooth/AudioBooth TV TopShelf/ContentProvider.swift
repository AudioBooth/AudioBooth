import Foundation
import TVServices

final class ContentProvider: TVTopShelfContentProvider {
  override func loadTopShelfContent() async -> (any TVTopShelfContent)? {
    guard let snapshot = TopShelfSnapshot.load() else { return nil }

    let collections = snapshot.sections.compactMap { section -> TVTopShelfItemCollection<TVTopShelfSectionedItem>? in
      let items = section.items.map(makeItem)
      guard !items.isEmpty else { return nil }
      let collection = TVTopShelfItemCollection(items: items)
      collection.title = section.title
      return collection
    }

    guard !collections.isEmpty else { return nil }
    return TVTopShelfSectionedContent(sections: collections)
  }

  private func makeItem(_ item: TopShelfSnapshot.Item) -> TVTopShelfSectionedItem {
    let shelfItem = TVTopShelfSectionedItem(identifier: item.id)
    shelfItem.title = item.title
    shelfItem.imageShape = .square

    if let imageURL = TopShelfSnapshot.imageURL(for: item.id),
      FileManager.default.fileExists(atPath: imageURL.path())
    {
      shelfItem.setImageURL(imageURL, for: [.screenScale1x, .screenScale2x])
    }
    if let playURL = TopShelfSnapshot.playURL(for: item.id) {
      shelfItem.playAction = TVTopShelfAction(url: playURL)
    }
    if let openURL = TopShelfSnapshot.openURL(for: item.id) {
      shelfItem.displayAction = TVTopShelfAction(url: openURL)
    }
    return shelfItem
  }
}
