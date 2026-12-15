import Combine
import Foundation

@Observable
@MainActor
public final class Server {
  nonisolated public let id: String
  nonisolated public let baseURL: URL
  public internal(set) var token: Credentials
  public internal(set) var customHeaders: [String: String]
  public internal(set) var alias: String?
  public internal(set) var routes: [URL]
  public private(set) var activeURL: URL

  @ObservationIgnored private var routeCheck: Task<Void, Never>?

  public enum Status: Sendable {
    case connected
    case connectionError
    case authenticationError
  }

  public var status: Status = .connected

  public var canAttemptRefresh: Bool {
    if case .bearer(_, let refreshToken, _, _) = token {
      return !refreshToken.isEmpty
    }
    return false
  }

  public var needsTokenRefresh: Bool {
    guard case .bearer(_, _, let expiresAt, _) = token else { return false }
    return Date().timeIntervalSince1970 >= expiresAt - Credentials.Policy.default.minimumValidity
  }

  func expireAccessToken() {
    guard case .bearer(let accessToken, let refreshToken, _, let legacyToken) = token else { return }
    token = .bearer(accessToken: accessToken, refreshToken: refreshToken, expiresAt: 0, legacyToken: legacyToken)
  }

  @ObservationIgnored
  private lazy var credentialsActor = CredentialsActor(server: self)

  public var freshToken: Credentials {
    get async throws {
      try await credentialsActor.credentials(policy: .default)
    }
  }

  public func freshToken(policy: Credentials.Policy) async throws -> Credentials {
    try await credentialsActor.credentials(policy: policy)
  }

  public let storage: UserDefaults

  @ObservationIgnored @Stored("username") public var username: String? = nil
  @ObservationIgnored @Stored("permissions") public var permissions: User.Permissions? = nil
  @ObservationIgnored @Stored("userType") public var userType: UserType? = nil
  @ObservationIgnored @Stored("defaultLibraryID") public var defaultLibraryID: String? = nil
  @ObservationIgnored @Stored("ereaderDevices") public var ereaderDevices: [EreaderDevice] = []
  @ObservationIgnored @Stored("sortingIgnorePrefix") public var sortingIgnorePrefix: Bool = false
  @ObservationIgnored @Stored("serverVersion") public var serverVersion: String? = nil
  @ObservationIgnored @Stored("activeRoute") private var storedActiveRoute: URL? = nil

  public func clearStorage() {
    storage.removePersistentDomain(forName: "connection.\(id)")
  }

  public func update(with authorize: Authorize) {
    status = .connected
    permissions = authorize.user.permissions
    username = authorize.user.username
    userType = authorize.user.type
    defaultLibraryID = authorize.userDefaultLibraryId
    ereaderDevices = authorize.ereaderDevices
    sortingIgnorePrefix = authorize.serverSettings.sortingIgnorePrefix
    serverVersion = authorize.serverSettings.version
  }

  public init(connection: Connection) {
    self.id = connection.id
    self.baseURL = connection.serverURL
    self.token = connection.token
    self.customHeaders = connection.customHeaders
    self.alias = connection.alias
    self.routes = connection.routes
    self.activeURL = connection.routes.first ?? connection.serverURL
    self.storage = UserDefaults(suiteName: "connection.\(connection.id)") ?? .standard
    if let storedActiveRoute, routes.contains(storedActiveRoute) {
      activeURL = storedActiveRoute
    }
  }
}

extension Server {
  func setRoutes(_ newRoutes: [URL]) {
    routes = newRoutes
    if !routes.contains(activeURL), let first = routes.first {
      activate(first)
    }
  }

  private func activate(_ route: URL) {
    guard route != activeURL else { return }
    activeURL = route
    storedActiveRoute = route
  }

  public func checkRoutes() async {
    guard routes.count > 1 else { return }

    if let routeCheck {
      await routeCheck.value
      return
    }

    let task = Task { [routes, customHeaders] in
      let current = activeURL
      for route in routes {
        let response = try? await NetworkDiscoveryService().fetchServerStatus(
          serverURL: route,
          headers: customHeaders,
          timeout: route.routeProbeTimeout
        )
        guard response != nil else { continue }
        if activeURL == current {
          activate(route)
          if status == .connectionError {
            status = .connected
          }
        }
        return
      }
    }
    routeCheck = task
    await task.value
    routeCheck = nil
  }
}

extension Server {
  @propertyWrapper
  public struct Stored<Value: Codable> {
    let key: String
    let defaultValue: Value

    public init(wrappedValue: Value, _ key: String) {
      self.key = key
      self.defaultValue = wrappedValue
    }

    @available(*, unavailable, message: "@Server.Stored is only usable on Server")
    public var wrappedValue: Value {
      get { fatalError() }
      set { fatalError() }
    }

    @MainActor
    public static subscript(
      _enclosingInstance instance: Server,
      wrapped wrappedKeyPath: ReferenceWritableKeyPath<Server, Value>,
      storage storageKeyPath: ReferenceWritableKeyPath<Server, Stored<Value>>
    ) -> Value {
      get {
        let wrapper = instance[keyPath: storageKeyPath]
        guard let data = instance.storage.data(forKey: wrapper.key),
          let value = try? JSONDecoder().decode(Value.self, from: data)
        else { return wrapper.defaultValue }
        return value
      }
      set {
        let wrapper = instance[keyPath: storageKeyPath]
        if let data = try? JSONEncoder().encode(newValue) {
          instance.storage.set(data, forKey: wrapper.key)
        }
      }
    }
  }
}
