import Foundation

struct TopShelfSnapshot: Codable {
  struct Section: Codable {
    let id: String
    let title: String
    var items: [Item]
  }

  struct Item: Codable {
    let id: String
    let title: String
  }

  var sections: [Section]

  static let continueListeningID = "continue-listening"

  static var directoryURL: URL? {
    guard let identifier = Bundle.main.object(forInfoDictionaryKey: "AppGroupIdentifier") as? String else {
      return nil
    }
    return FileManager.default
      .containerURL(forSecurityApplicationGroupIdentifier: identifier)?
      .appending(path: "Library/Caches/TopShelf", directoryHint: .isDirectory)
  }

  static func imageURL(for itemID: String) -> URL? {
    directoryURL?.appending(path: "\(itemID).jpg")
  }

  static func playURL(for itemID: String) -> URL? {
    URL(string: "audiobooth://play/\(itemID)")
  }

  static func openURL(for itemID: String) -> URL? {
    URL(string: "audiobooth://open/\(itemID)")
  }

  static func load() -> TopShelfSnapshot? {
    guard
      let url = directoryURL?.appending(path: "snapshot.json"),
      let data = try? Data(contentsOf: url)
    else { return nil }
    return try? JSONDecoder().decode(TopShelfSnapshot.self, from: data)
  }

  func save() throws {
    guard let directoryURL = Self.directoryURL else { return }
    try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
    let data = try JSONEncoder().encode(self)
    try data.write(to: directoryURL.appending(path: "snapshot.json"), options: .atomic)
  }
}
