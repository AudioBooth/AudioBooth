import Foundation

enum TVLibraryFilter: Equatable {
  case explicit
  case abridged
  case progress(String)
  case authors(String, String)
  case narrators(String)
  case genres(String)
  case tags(String)
  case languages(String)
  case publishers(String)
  case publishedDecades(String)
  case series(String, String)

  var apiFilterString: String {
    switch self {
    case .explicit: "explicit"
    case .abridged: "abridged"
    case .progress(let name):
      "progress.\(Data(name.lowercased().replacingOccurrences(of: " ", with: "-").utf8).base64EncodedString())"
    case .authors(let id, _): "authors.\(Data(id.utf8).base64EncodedString())"
    case .narrators(let name): "narrators.\(Data(name.utf8).base64EncodedString())"
    case .genres(let name): "genres.\(Data(name.utf8).base64EncodedString())"
    case .tags(let name): "tags.\(Data(name.utf8).base64EncodedString())"
    case .languages(let name): "languages.\(Data(name.utf8).base64EncodedString())"
    case .publishers(let name): "publishers.\(Data(name.utf8).base64EncodedString())"
    case .publishedDecades(let decade): "publishedDecades.\(Data(decade.utf8).base64EncodedString())"
    case .series(let id, _): "series.\(Data(id.utf8).base64EncodedString())"
    }
  }

  var displayName: String {
    switch self {
    case .explicit: String(localized: "Explicit")
    case .abridged: String(localized: "Abridged")
    case .progress(let name): name
    case .authors(_, let name): name
    case .narrators(let name): name
    case .genres(let name): name
    case .tags(let name): name
    case .languages(let name): name
    case .publishers(let name): name
    case .publishedDecades(let decade): decade
    case .series(_, let name): name
    }
  }

  var categoryName: String? {
    switch self {
    case .explicit, .abridged: nil
    case .progress: "progress"
    case .authors: "authors"
    case .narrators: "narrators"
    case .genres: "genres"
    case .tags: "tags"
    case .languages: "languages"
    case .publishers: "publishers"
    case .publishedDecades: "publishedDecades"
    case .series: "series"
    }
  }
}
