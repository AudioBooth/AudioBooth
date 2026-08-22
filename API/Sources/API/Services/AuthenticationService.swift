import Foundation
import Logging
import Nuke
import SimpleKeychain

@MainActor
public final class AuthenticationService: ObservableObject {
  private let audiobookshelf: Audiobookshelf
  private let keychain = SimpleKeychain(service: "me.jgrenier.AudioBS")

  enum Keys {
    static let connections = "audiobookshelf_server_connections"
    static let activeServerID = "audiobookshelf_active_server_id"
  }

  private var connections: [String: Connection] = [:] {
    didSet {
      do {
        if !connections.isEmpty {
          let data = try JSONEncoder().encode(connections)
          try keychain.set(data, forKey: Keys.connections)
        } else {
          try keychain.deleteItem(forKey: Keys.connections)
        }
      } catch {
        AppLogger.authentication.error("Failed to persist connections to keychain: \(error)")
      }
    }
  }

  public var servers: [String: Server] = [:]

  public var onTokenUpdated: (() -> Void)?

  public private(set) var server: Server? {
    didSet {
      persistActiveServerID(server?.id)
      refreshRedactedHosts()
      audiobookshelf.setupNetworkService()
    }
  }

  public var serverURL: URL? { server?.activeURL }
  public var isAuthenticated: Bool { server != nil }

  init(audiobookshelf: Audiobookshelf) {
    self.audiobookshelf = audiobookshelf

    if let data = try? keychain.data(forKey: Keys.connections),
      let decoded = try? JSONDecoder().decode([String: Connection].self, from: data)
    {
      self.connections = decoded
      self.servers = decoded.mapValues { Server(connection: $0) }

      let storedActiveServerID =
        (try? keychain.string(forKey: Keys.activeServerID))
        ?? UserDefaults.standard.string(forKey: Keys.activeServerID)

      collapseDuplicateConnections(preferring: storedActiveServerID)

      let activeServer = storedActiveServerID.flatMap { servers[$0] } ?? preferredServer()
      self.server = activeServer
      persistActiveServerID(activeServer?.id)
    }

    refreshRedactedHosts()
  }

  private func persistActiveServerID(_ serverID: String?) {
    if let serverID {
      UserDefaults.standard.set(serverID, forKey: Keys.activeServerID)
      try? keychain.set(serverID, forKey: Keys.activeServerID)
    } else {
      UserDefaults.standard.removeObject(forKey: Keys.activeServerID)
      try? keychain.deleteItem(forKey: Keys.activeServerID)
    }
  }

  public func login(
    serverURL: String,
    username: String,
    password: String,
    customHeaders: [String: String] = [:],
    existingServerID: String? = nil
  ) async throws -> String {
    guard let baseURL = URL(string: serverURL) else {
      throw Audiobookshelf.AudiobookshelfError.invalidURL
    }

    let loginService = NetworkService(baseURL: baseURL)

    struct LoginRequest: Codable {
      let username: String
      let password: String
    }

    let loginRequest = LoginRequest(username: username, password: password)
    var headers = customHeaders
    headers["x-return-tokens"] = "true"

    let request = NetworkRequest<Authorize>(
      path: "/login",
      method: .post,
      body: loginRequest,
      headers: headers
    )

    let response = try await loginService.send(request)
    guard let authToken = response.value.user.credentials else {
      throw Audiobookshelf.AudiobookshelfError.loginFailed("No token received from server")
    }

    let connectionID = try upsertConnection(
      serverURL: baseURL,
      token: authToken,
      customHeaders: customHeaders,
      existingServerID: existingServerID,
      username: response.value.user.username ?? username
    )
    servers[connectionID]?.update(with: response.value)
    return connectionID
  }

  public func loginWithOIDC(
    serverURL: String,
    code: String,
    verifier: String,
    state: String?,
    cookies: [HTTPCookie],
    customHeaders: [String: String] = [:],
    existingServerID: String? = nil
  ) async throws -> String {
    AppLogger.authentication.info("loginWithOIDC called for server: \(serverURL)")
    AppLogger.authentication.debug(
      "Request parameters - code length: \(code.count), verifier length: \(verifier.count), state: \(state ?? "nil"), cookies: \(cookies.count), custom headers: \(customHeaders.count)"
    )

    guard let baseURL = URL(string: serverURL) else {
      AppLogger.authentication.error("Invalid server URL: \(serverURL)")
      throw Audiobookshelf.AudiobookshelfError.invalidURL
    }

    let loginService = NetworkService(baseURL: baseURL)

    var query: [String: String] = [
      "code": code,
      "code_verifier": verifier,
    ]

    if let state {
      query["state"] = state
    }

    let cookieString = cookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")

    var headers = customHeaders
    headers["Cookie"] = cookieString
    headers["x-return-tokens"] = "true"

    AppLogger.authentication.info("Sending OIDC callback request to /auth/openid/callback")
    AppLogger.authentication.debug(
      "Query parameters: \(query.keys.joined(separator: ", "))"
    )

    let request = NetworkRequest<Authorize>(
      path: "/auth/openid/callback",
      method: .get,
      query: query,
      headers: headers
    )

    do {
      let response = try await loginService.send(request)
      guard let authToken = response.value.user.credentials else {
        throw Audiobookshelf.AudiobookshelfError.loginFailed("No token received from server")
      }
      AppLogger.authentication.info("OIDC login successful")

      let connectionID = try upsertConnection(
        serverURL: baseURL,
        token: authToken,
        customHeaders: customHeaders,
        existingServerID: existingServerID,
        username: response.value.user.username
      )
      servers[connectionID]?.update(with: response.value)
      return connectionID
    } catch {
      AppLogger.authentication.error(
        "OIDC login request failed: \(error.localizedDescription)"
      )
      if let error = error as? URLError {
        AppLogger.authentication.error("URLError code: \(error.code.rawValue)")
      }
      throw Audiobookshelf.AudiobookshelfError.networkError(
        "OIDC login failed: \(error.localizedDescription)"
      )
    }
  }

  public func switchToServer(_ serverID: String) throws {
    guard let newServer = servers[serverID] else {
      throw Audiobookshelf.AudiobookshelfError.networkError("Server not found")
    }
    server = newServer
    ImagePipeline.shared = .audioBooth(customHeaders: newServer.customHeaders)
  }

  @discardableResult
  public func restoreConnection(_ connection: Connection) -> String {
    let matchedServerID = matchingConnectionID(
      serverURL: connection.serverURL,
      token: connection.token,
      username: nil
    )

    let resolved: Connection
    if let matchedServerID, matchedServerID != connection.id {
      resolved = Connection(
        id: matchedServerID,
        serverURL: connection.serverURL,
        token: connection.token,
        customHeaders: connection.customHeaders,
        alias: connection.alias ?? servers[matchedServerID]?.alias,
        alternativeURL: connection.alternativeURL ?? servers[matchedServerID]?.alternativeURL,
        isUsingAlternativeURL: connection.isUsingAlternativeURL
      )
    } else {
      resolved = connection
    }

    connections[resolved.id] = resolved

    let restoredServer = Server(connection: resolved)
    servers[resolved.id] = restoredServer
    server = restoredServer

    return resolved.id
  }

  public func verifyRoute(_ url: URL, for serverID: String) async throws {
    guard let server = servers[serverID] else {
      throw Audiobookshelf.AudiobookshelfError.networkError("Server not found")
    }

    let request = NetworkRequest<Authorize>(path: "/api/authorize", method: .post, body: nil)

    let routeService = NetworkService(baseURL: url) {
      let freshToken = try? await server.freshToken
      guard let credentials = freshToken else { return [:] }
      var headers = await server.customHeaders
      headers["Authorization"] = credentials.bearer
      return headers
    }

    _ = try await routeService.send(request)
  }

  public func updateRoutes(_ serverID: String, routes: [URL]) {
    guard let server = servers[serverID] else { return }
    server.setRoutes(routes.insertingRoute(server.baseURL))
    connections[serverID] = Connection(server)
    refreshRedactedHosts()
  }

  func refreshRedactedHosts() {
    RedactedHosts.shared.update(hosts: server?.routes.compactMap(\.host) ?? [])
  }

  public func updateAlias(_ serverID: String, alias: String?) {
    guard let server = servers[serverID] else { return }

    server.alias = alias

    connections[serverID] = Connection(server)
  }

  public func updateCustomHeaders(_ serverID: String, customHeaders: [String: String]) {
    guard let server = servers[serverID] else { return }

    server.customHeaders = customHeaders

    if self.server?.id == serverID {
      ImagePipeline.shared = .audioBooth(customHeaders: customHeaders)
    }

    var allConnections = connections
    allConnections[serverID] = Connection(server)
    connections = allConnections
  }

  public func updateToken(_ serverID: String, token: Credentials) {
    guard let server = servers[serverID] else { return }

    server.token = token

    connections[serverID] = Connection(server)
    onTokenUpdated?()
  }

  public func removeServer(_ serverID: String) {
    servers[serverID]?.clearStorage()

    var allConnections = connections
    allConnections.removeValue(forKey: serverID)
    connections = allConnections

    servers.removeValue(forKey: serverID)

    if server?.id == serverID {
      server = nil
    }
  }

  private func normalizedURL(_ url: URL) -> String {
    var value = url.absoluteString.lowercased()
    while value.hasSuffix("/") { value.removeLast() }
    return value
  }

  private func tokenIdentity(_ token: Credentials) -> String? {
    switch token {
    case .legacy(let value):
      return JWT(value)?.identity
    case .apiKey(let key):
      return JWT(key)?.identity
    case .bearer(let accessToken, let refreshToken, _, let legacyToken):
      return JWT(accessToken)?.identity
        ?? JWT(refreshToken)?.identity
        ?? legacyToken.flatMap { JWT($0)?.identity }
    }
  }

  private func connectionIdentity(_ connection: Connection) -> String? {
    tokenIdentity(connection.token) ?? servers[connection.id]?.username
  }

  private func isUnusable(_ token: Credentials) -> Bool {
    switch token {
    case .legacy(let value):
      return value.isEmpty
    case .apiKey(let key):
      return key.isEmpty
    case .bearer(let accessToken, let refreshToken, _, let legacyToken):
      return accessToken.isEmpty && refreshToken.isEmpty && (legacyToken ?? "").isEmpty
    }
  }

  private func tokenRank(_ token: Credentials) -> TimeInterval {
    switch token {
    case .legacy, .apiKey:
      return .greatestFiniteMagnitude
    case .bearer(_, let refreshToken, let expiresAt, _):
      return refreshToken.isEmpty ? -1 : expiresAt
    }
  }

  private func preferredServer() -> Server? {
    connections.values
      .sorted { isPreferred($0, over: $1, activeServerID: nil) }
      .first
      .flatMap { servers[$0.id] }
  }

  private func isPreferred(_ left: Connection, over right: Connection, activeServerID: String?) -> Bool {
    let leftUsable = !isUnusable(left.token)
    let rightUsable = !isUnusable(right.token)
    if leftUsable != rightUsable { return leftUsable }

    let leftActive = left.id == activeServerID
    let rightActive = right.id == activeServerID
    if leftActive != rightActive { return leftActive }

    let leftRank = tokenRank(left.token)
    let rightRank = tokenRank(right.token)
    return leftRank == rightRank ? left.id < right.id : leftRank > rightRank
  }

  private func matchingConnectionID(serverURL: URL, token: Credentials, username: String?) -> String? {
    guard let identity = username ?? tokenIdentity(token) else { return nil }
    let target = normalizedURL(serverURL)

    return connections.values.first { connection in
      normalizedURL(connection.serverURL) == target && connectionIdentity(connection) == identity
    }?.id
  }

  private func collapseDuplicateConnections(preferring activeServerID: String?) {
    var removableIDs: Set<String> = []

    let groupedByURL = Dictionary(grouping: connections.values, by: { normalizedURL($0.serverURL) })
    for group in groupedByURL.values where group.count > 1 {
      guard group.contains(where: { !isUnusable($0.token) }) else { continue }
      for connection in group where isUnusable(connection.token) && connection.id != activeServerID {
        removableIDs.insert(connection.id)
      }
    }

    let remaining = connections.values.filter { !removableIDs.contains($0.id) }
    let groupedByIdentity = Dictionary(grouping: remaining) { connection -> String in
      guard let identity = connectionIdentity(connection) else { return connection.id }
      return "\(normalizedURL(connection.serverURL))|\(identity)"
    }

    for group in groupedByIdentity.values where group.count > 1 {
      let ordered = group.sorted { isPreferred($0, over: $1, activeServerID: activeServerID) }
      guard let survivor = ordered.first else { continue }

      for duplicate in ordered.dropFirst() {
        adoptLibrarySelection(from: duplicate.id, to: survivor.id)
        removableIDs.insert(duplicate.id)
      }
    }

    guard !removableIDs.isEmpty else { return }

    for serverID in removableIDs {
      removeServer(serverID)
    }

    AppLogger.authentication.info("Removed \(removableIDs.count) duplicate connection(s)")
  }

  private func adoptLibrarySelection(from sourceID: String, to destinationID: String) {
    guard let source = servers[sourceID]?.storage,
      let destination = servers[destinationID]?.storage
    else { return }

    for key in [LibrariesService.Keys.library, LibrariesService.Keys.libraries] {
      guard destination.data(forKey: key) == nil, let data = source.data(forKey: key) else { continue }
      destination.set(data, forKey: key)
    }
  }

  private func upsertConnection(
    serverURL: URL,
    token: Credentials,
    customHeaders: [String: String],
    existingServerID: String?,
    username: String?
  ) throws -> String {
    let matchedServerID =
      existingServerID
      ?? matchingConnectionID(serverURL: serverURL, token: token, username: username)

    if let matchedServerID {
      guard let existingServer = servers[matchedServerID] else {
        throw Audiobookshelf.AudiobookshelfError.networkError("Server not found")
      }

      existingServer.token = token
      existingServer.customHeaders = customHeaders

      let updatedConnection = Connection(
        id: matchedServerID,
        serverURL: serverURL,
        token: token,
        customHeaders: customHeaders,
        alias: existingServer.alias,
        routes: existingServer.routes
      )

      var allConnections = connections
      allConnections[matchedServerID] = updatedConnection
      connections = allConnections

      return matchedServerID
    } else {
      let newConnection = Connection(
        serverURL: serverURL,
        token: token,
        customHeaders: customHeaders
      )
      let newServer = Server(connection: newConnection)

      var allConnections = connections
      allConnections[newConnection.id] = newConnection
      connections = allConnections

      servers[newConnection.id] = newServer

      return newConnection.id
    }
  }

  public func logout(serverID: String) {
    if server?.id == serverID {
      audiobookshelf.libraries.current = nil
      ImagePipeline.shared.cache.removeAll()
    }
    audiobookshelf.libraries.clearAllCaches()
    removeServer(serverID)
  }

  public func authorize() async throws -> Authorize {
    guard let networkService = audiobookshelf.networkService else {
      throw Audiobookshelf.AudiobookshelfError.networkError(
        "Network service not configured. Please login first."
      )
    }

    let request = NetworkRequest<Authorize>(
      path: "/api/authorize",
      method: .post,
      body: nil
    )

    do {
      let response = try await networkService.send(request)
      let authorize = response.value
      server?.update(with: authorize)
      if let server, let legacyToken = authorize.user.token, !legacyToken.isEmpty,
        case .bearer(let accessToken, let refreshToken, let expiresAt, let currentLegacyToken) = server.token,
        currentLegacyToken != legacyToken
      {
        updateToken(
          server.id,
          token: .bearer(
            accessToken: accessToken,
            refreshToken: refreshToken,
            expiresAt: expiresAt,
            legacyToken: legacyToken
          )
        )
      }
      return authorize
    } catch {
      throw Audiobookshelf.AudiobookshelfError.networkError(
        "Failed to fetch user data: \(error.localizedDescription)"
      )
    }
  }

  public func fetchListeningHistory(page: Int, itemsPerPage: Int) async throws -> ListeningHistoryResponse {
    guard let networkService = audiobookshelf.networkService else {
      throw Audiobookshelf.AudiobookshelfError.networkError(
        "Network service not configured. Please login first."
      )
    }

    let request = NetworkRequest<ListeningHistoryResponse>(
      path: "/api/me/listening-sessions",
      method: .get,
      query: [
        "page": String(page),
        "itemsPerPage": String(itemsPerPage),
      ]
    )

    do {
      let response = try await networkService.send(request)
      return response.value
    } catch {
      throw Audiobookshelf.AudiobookshelfError.networkError(
        "Failed to fetch listening history: \(error.localizedDescription)"
      )
    }
  }

  public func fetchListeningStats() async throws -> ListeningStats {
    guard let networkService = audiobookshelf.networkService else {
      throw Audiobookshelf.AudiobookshelfError.networkError(
        "Network service not configured. Please login first."
      )
    }

    let request = NetworkRequest<ListeningStats>(
      path: "/api/me/listening-stats",
      method: .get
    )

    do {
      let response = try await networkService.send(request)
      return response.value
    } catch {
      throw Audiobookshelf.AudiobookshelfError.networkError(
        "Failed to fetch listening stats: \(error.localizedDescription)"
      )
    }
  }

  public func fetchYearStats(year: Int) async throws -> YearStats {
    guard let networkService = audiobookshelf.networkService else {
      throw Audiobookshelf.AudiobookshelfError.networkError(
        "Network service not configured. Please login first."
      )
    }

    let request = NetworkRequest<YearStats>(
      path: "/api/me/stats/year/\(year)",
      method: .get
    )

    do {
      let response = try await networkService.send(request)
      return response.value
    } catch {
      throw Audiobookshelf.AudiobookshelfError.networkError(
        "Failed to fetch year stats: \(error.localizedDescription)"
      )
    }
  }

  public func loginWithAPIKey(
    serverURL: String,
    apiKey: String,
    customHeaders: [String: String] = [:],
    existingServerID: String? = nil
  ) async throws -> String {
    guard let baseURL = URL(string: serverURL) else {
      throw Audiobookshelf.AudiobookshelfError.invalidURL
    }

    let token = Credentials.apiKey(key: apiKey)
    var headers = customHeaders
    headers["Authorization"] = token.bearer

    let validateService = NetworkService(baseURL: baseURL)
    let request = NetworkRequest<Authorize>(
      path: "/api/authorize",
      method: .post,
      headers: headers
    )

    let response = try await validateService.send(request)

    let connectionID = try upsertConnection(
      serverURL: baseURL,
      token: token,
      customHeaders: customHeaders,
      existingServerID: existingServerID,
      username: response.value.user.username
    )
    servers[connectionID]?.update(with: response.value)
    return connectionID
  }

  public func loginWithJWT(
    serverURL: URL,
    token: String,
    customHeaders: [String: String] = [:],
    alias: String? = nil
  ) async throws -> String {
    switch JWT(token)?.type {
    case .api:
      let connectionID = try await loginWithAPIKey(
        serverURL: serverURL.absoluteString,
        apiKey: token,
        customHeaders: customHeaders
      )
      if let alias {
        updateAlias(connectionID, alias: alias)
      }
      try switchToServer(connectionID)
      return connectionID

    case .refresh:
      let connection = Connection(
        serverURL: serverURL,
        token: .bearer(accessToken: "", refreshToken: token, expiresAt: 0, legacyToken: nil),
        customHeaders: customHeaders,
        alias: alias
      )
      let server = Server(connection: connection)

      _ = try await refreshToken(for: server)

      return restoreConnection(Connection(server))

    case .access, .unknown, nil:
      throw Audiobookshelf.AudiobookshelfError.loginFailed("Unsupported token type")
    }
  }

  func refreshToken(for server: Server) async throws -> Credentials {
    if case .apiKey = server.token {
      return server.token
    }

    guard case .bearer(_, let refreshToken, _, let legacyToken) = server.token else {
      throw Audiobookshelf.AudiobookshelfError.loginFailed("Token not in correct format")
    }

    struct Response: Codable {
      struct User: Codable {
        let accessToken: String
        let refreshToken: String
      }
      let user: User
    }

    let networkService = NetworkService(server: server)

    var headers = server.customHeaders
    headers["x-refresh-token"] = refreshToken

    func sendRefresh(timeout: TimeInterval) async throws -> Response.User {
      let request = NetworkRequest<Response>(
        path: "/auth/refresh",
        method: .post,
        body: nil,
        headers: headers,
        timeout: timeout
      )
      return try await networkService.send(request).value.user
    }

    func sendRefreshWithRetries() async throws -> Response.User {
      for timeout: TimeInterval in [30, 60] {
        do {
          return try await sendRefresh(timeout: timeout)
        } catch let error as URLError where error.code == .timedOut {
          AppLogger.authentication.warning(
            "Token refresh timed out after \(Int(timeout))s, retrying with the same refresh token"
          )
        }
      }
      return try await sendRefresh(timeout: 120)
    }

    let user = try await sendRefreshWithRetries()

    guard let newExpiresAt = JWT(user.accessToken)?.exp else {
      throw Audiobookshelf.AudiobookshelfError.loginFailed("Failed to decode refreshed JWT token")
    }

    let newToken = Credentials.bearer(
      accessToken: user.accessToken,
      refreshToken: user.refreshToken,
      expiresAt: newExpiresAt,
      legacyToken: legacyToken
    )

    server.token = newToken
    updateToken(server.id, token: newToken)

    return newToken
  }

  public func checkServersHealth() async {
    for (serverID, _) in servers {
      _ = try? await self.audiobookshelf.libraries.fetch(serverID: serverID)
    }
  }
}
