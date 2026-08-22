import Foundation

public struct Connection: Codable, Sendable {
  public let id: String
  public let serverURL: URL
  public let token: Credentials
  public let customHeaders: [String: String]
  public let alias: String?
  public let routes: [URL]

  public init(
    id: String? = nil,
    serverURL: URL,
    token: Credentials,
    customHeaders: [String: String] = [:],
    alias: String? = nil,
    routes: [URL] = []
  ) {
    self.id = id ?? UUID().uuidString
    self.serverURL = serverURL
    self.token = token
    self.customHeaders = customHeaders
    self.alias = alias
    self.routes = routes.insertingRoute(serverURL)
  }

  @MainActor
  public init(_ server: Server) {
    self.init(
      id: server.id,
      serverURL: server.baseURL,
      token: server.token,
      customHeaders: server.customHeaders,
      alias: server.alias,
      routes: server.routes
    )
  }

  private enum LegacyCodingKeys: String, CodingKey {
    case alternativeURL
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decode(String.self, forKey: .id)
    let serverURL = try container.decode(URL.self, forKey: .serverURL)
    self.serverURL = serverURL
    if let legacy = try? container.decode(String.self, forKey: .token) {
      token = .legacy(token: legacy)
    } else {
      token = try container.decode(Credentials.self, forKey: .token)
    }
    customHeaders = try container.decode([String: String].self, forKey: .customHeaders)
    alias = try container.decodeIfPresent(String.self, forKey: .alias)

    if let routes = try? container.decodeIfPresent([URL].self, forKey: .routes) {
      self.routes = routes.insertingRoute(serverURL)
    } else {
      let alternativeURL = try? decoder.container(keyedBy: LegacyCodingKeys.self)
        .decodeIfPresent(URL.self, forKey: .alternativeURL)
      routes = alternativeURL.map { [serverURL].insertingRoute($0) } ?? [serverURL]
    }
  }
}

public enum Credentials: Codable, Sendable {
  case legacy(token: String)
  case bearer(accessToken: String, refreshToken: String, expiresAt: TimeInterval, legacyToken: String?)
  case apiKey(key: String)

  public var bearer: String {
    switch self {
    case .legacy(let token):
      return "Bearer \(token)"
    case .bearer(let accessToken, _, _, _):
      return "Bearer \(accessToken)"
    case .apiKey(let key):
      return "Bearer \(key)"
    }
  }
}

extension Credentials {
  public enum Policy: Sendable {
    case `default`
    case download

    var minimumValidity: TimeInterval {
      switch self {
      case .default: 60
      case .download: 50 * 60
      }
    }
  }
}

public struct JWT {
  public enum Category: String {
    case access
    case api
    case refresh
    case unknown
  }

  public let exp: TimeInterval?
  public let type: Category
  public let userID: String?
  public let username: String?

  public var identity: String? { username ?? userID }

  public init?(_ token: String) {
    let parts = token.split(separator: ".")
    guard parts.count == 3 else { return nil }

    let payload = String(parts[1])
    var base64 =
      payload
      .replacingOccurrences(of: "-", with: "+")
      .replacingOccurrences(of: "_", with: "/")

    let paddingLength = (4 - base64.count % 4) % 4
    base64 += String(repeating: "=", count: paddingLength)

    guard let data = Data(base64Encoded: base64),
      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else {
      return nil
    }

    self.exp = json["exp"] as? TimeInterval
    self.type = (json["type"] as? String).flatMap(Category.init) ?? .unknown
    self.userID = json["userId"] as? String
    self.username = json["username"] as? String
  }
}
