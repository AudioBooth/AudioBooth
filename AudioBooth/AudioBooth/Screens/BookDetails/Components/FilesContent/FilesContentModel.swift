import API
import Foundation
import Nuke

final class FilesContentModel: FilesContent.Model {
  private let bookID: String

  init(
    files: [FilesContent.File],
    bookID: String
  ) {
    self.bookID = bookID
    super.init(files: files)
  }

  override func onFileTapped(_ file: FilesContent.File) {
    switch file.kind {
    case .ebook: openEbook(file)
    case .image: openImage(file)
    }
  }

  private func openEbook(_ file: FilesContent.File) {
    guard let url = file.url(for: bookID) else {
      Toast(error: "Unable to open ebook").show()
      return
    }

    ebookReader = PlayerManager.shared.presentReader(.temporary(url))
  }

  private func openImage(_ file: FilesContent.File) {
    let itemID = bookID
    let ino = file.ino
    let updatedAt = Int(file.updatedAt.timeIntervalSince1970 * 1000)

    openedImage = FilesContent.OpenedImage(
      id: ino,
      request: ImageRequest(
        id: "/api/items/\(itemID)/file/\(ino)?ts=\(updatedAt)",
        data: { @MainActor in
          try await Audiobookshelf.shared.misc.fetchLibraryFile(itemID: itemID, ino: ino)
        }
      )
    )
  }
}

extension FilesContent.File {
  init(_ libraryFile: Book.LibraryFile, kind: Kind) {
    self.init(
      kind: kind,
      filename: libraryFile.metadata.filename,
      size: libraryFile.metadata.size,
      ino: libraryFile.ino,
      updatedAt: libraryFile.updatedAt
    )
  }

  func url(for bookID: String) -> URL? {
    guard let serverURL = Audiobookshelf.shared.serverURL,
      let token = Audiobookshelf.shared.authentication.server?.token
    else {
      return nil
    }

    var url = serverURL.appendingPathComponent("api/items/\(bookID)/file/\(ino)")
    switch token {
    case .legacy(let value), .bearer(let value, _, _, _), .apiKey(let value):
      url.append(queryItems: [URLQueryItem(name: "token", value: value)])
    }

    return url
  }
}
