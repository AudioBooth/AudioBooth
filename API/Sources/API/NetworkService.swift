import Foundation
import Logging
import Pulse

enum HTTPMethod: String {
  case get = "GET"
  case post = "POST"
  case patch = "PATCH"
  case delete = "DELETE"
}

public enum NetworkError: LocalizedError {
  case httpError(statusCode: Int, message: String?)
  case invalidResponse
  case decodingError(Error)
  case localNetworkPermission

  public var errorDescription: String? {
    switch self {
    case .httpError(let statusCode, let message):
      switch statusCode {
      case 401:
        return "Invalid username or password. Please check your credentials and try again."
      case 403:
        return "Access forbidden. Please check your credentials."
      case 404:
        return "Server not found. Please check the server URL and try again."
      case 405:
        return "The server rejected the request. If it uses HTTPS, change the address to https:// and try again."
      case 500...599:
        return "Server error. Please try again later or contact your server administrator."
      default:
        return message ?? "HTTP error \(statusCode)"
      }
    case .invalidResponse:
      return "Invalid server response"
    case .decodingError(let error):
      let message = "Failed to decode server response: \(error.localizedDescription)"
      guard let path = (error as? DecodingError)?.fieldPath else { return message }
      return "\(message) (\(path))"
    case .localNetworkPermission:
      return
        "The internet connection appears to be offline. If connecting to a local address, check that Local Network access is enabled in Settings → Privacy & Security → Local Network."
    }
  }
}

private extension DecodingError {
  var fieldPath: String? {
    let codingPath: [any CodingKey]
    switch self {
    case .keyNotFound(let key, let context):
      codingPath = context.codingPath + [key]
    case .typeMismatch(_, let context), .valueNotFound(_, let context), .dataCorrupted(let context):
      codingPath = context.codingPath
    @unknown default:
      return nil
    }
    guard !codingPath.isEmpty else { return nil }
    return codingPath.map(\.stringValue).joined(separator: ".")
  }
}

struct NetworkRequest<T: Decodable> {
  let path: String
  let method: HTTPMethod
  let body: (any Encodable)?
  let query: [String: String]?
  let headers: [String: String]?
  let timeout: TimeInterval?
  let discretionary: Bool

  init(
    path: String,
    method: HTTPMethod = .get,
    body: (any Encodable)? = nil,
    query: [String: String]? = nil,
    headers: [String: String]? = nil,
    timeout: TimeInterval? = nil,
    discretionary: Bool = false
  ) {
    self.path = path
    self.method = method
    self.body = body
    self.query = query
    self.headers = headers
    self.timeout = timeout
    self.discretionary = discretionary
  }
}

struct NetworkResponse<T: Decodable> {
  let value: T
}

final class NetworkService: @unchecked Sendable {
  private let baseURL: URL?
  private let headersProvider: @Sendable () async -> [String: String]
  private weak var server: Server?

  private static let session: URLSessionProtocol = {
    let config = URLSessionConfiguration.default
    config.timeoutIntervalForRequest = 30
    config.timeoutIntervalForResource = 120

    config.httpAdditionalHeaders = ["User-Agent": userAgent]

    #if os(watchOS)
    config.timeoutIntervalForResource = 300
    config.allowsExpensiveNetworkAccess = true
    config.allowsConstrainedNetworkAccess = true
    config.allowsCellularAccess = true
    #endif

    #if os(watchOS)
    return URLSession(configuration: config)
    #else
    return URLSessionProxy(configuration: config)
    #endif
  }()

  private static let discretionarySession: URLSessionProtocol = {
    let discretionaryConfig = URLSessionConfiguration.default
    discretionaryConfig.timeoutIntervalForRequest = 30
    discretionaryConfig.timeoutIntervalForResource = 60

    discretionaryConfig.httpAdditionalHeaders = ["User-Agent": userAgent]

    #if os(watchOS)
    discretionaryConfig.timeoutIntervalForResource = 300
    discretionaryConfig.allowsExpensiveNetworkAccess = true
    discretionaryConfig.allowsConstrainedNetworkAccess = true
    discretionaryConfig.allowsCellularAccess = true
    discretionaryConfig.waitsForConnectivity = true
    #endif

    #if os(iOS)
    discretionaryConfig.sessionSendsLaunchEvents = true
    discretionaryConfig.isDiscretionary = true
    discretionaryConfig.shouldUseExtendedBackgroundIdleMode = true
    #endif

    #if os(watchOS)
    return URLSession(configuration: discretionaryConfig)
    #else
    return URLSessionProxy(configuration: discretionaryConfig)
    #endif
  }()

  private static let userAgent: String = {
    let os = ProcessInfo.processInfo.operatingSystemVersion
    let osVersion = "\(os.majorVersion)_\(os.minorVersion)_\(os.patchVersion)"

    #if targetEnvironment(macCatalyst)
    let platform = "Macintosh; Mac OS X \(osVersion)"
    #elseif os(watchOS)
    let platform = "Apple Watch; watchOS/\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
    #else
    let platform =
      Device.identifier.hasPrefix("iPad")
      ? "iPad; CPU OS \(osVersion) like Mac OS X"
      : "iPhone; CPU iPhone OS \(osVersion) like Mac OS X"
    #endif

    let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"

    return "AudioBooth/\(appVersion) (\(platform))"
  }()

  private let decoder: JSONDecoder = {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .custom { decoder in
      let container = try decoder.singleValueContainer()
      let timestamp = try container.decode(Int64.self)
      return Date(timeIntervalSince1970: TimeInterval(timestamp / 1000))
    }
    return decoder
  }()

  init(
    baseURL: URL? = nil,
    server: Server? = nil,
    headersProvider: @escaping @Sendable () async -> [String: String] = { [:] }
  ) {
    self.baseURL = baseURL
    self.server = server
    self.headersProvider = headersProvider
  }

  private static let fallbackURLErrorCodes: Set<URLError.Code> = [
    .timedOut,
    .cannotFindHost,
    .cannotConnectToHost,
    .networkConnectionLost,
    .dnsLookupFailed,
    .notConnectedToInternet,
    .secureConnectionFailed,
  ]

  func send<T: Decodable>(_ request: NetworkRequest<T>) async throws -> NetworkResponse<T> {
    if baseURL == nil, let server, let timeout = request.timeout, timeout > 10,
      await server.activeURL.routeKind <= .lan
    {
      await server.checkRoutes()
    }

    let initialRoute = await server?.activeURL

    do {
      return try await performRequest(request)
    } catch {
      let isRecoverable =
        if let urlError = error as? URLError {
          Self.fallbackURLErrorCodes.contains(urlError.code)
        } else if case NetworkError.localNetworkPermission = error {
          true
        } else {
          false
        }

      guard isRecoverable, baseURL == nil, let server, let initialRoute else {
        throw error
      }

      if await server.activeURL == initialRoute {
        await server.checkRoutes()
        guard await server.activeURL != initialRoute else { throw error }
        AppLogger.network.info("Request failed with network error, retrying with another route")
      }

      return try await performRequest(request)
    }
  }

  private func updateStatus(_ status: Server.Status) async {
    guard let server else { return }
    await MainActor.run { server.status = status }
  }

  private func performRequest<T: Decodable>(_ request: NetworkRequest<T>) async throws -> NetworkResponse<T> {
    let urlRequest = try await buildURLRequest(from: request)

    AppLogger.network.info(
      "Sending \(urlRequest.httpMethod ?? "GET") request to: \(urlRequest.url?.absoluteString ?? "unknown")"
    )

    let selectedSession = request.discretionary ? Self.discretionarySession : Self.session

    do {
      let (data, response) = try await selectedSession.data(for: urlRequest)

      guard let httpResponse = response as? HTTPURLResponse else {
        AppLogger.network.error("Received non-HTTP response")
        await updateStatus(.connectionError)
        throw NetworkError.invalidResponse
      }

      guard 200...299 ~= httpResponse.statusCode else {
        let responseBody = String(data: data, encoding: .utf8) ?? "Unable to decode response body"
        AppLogger.network.error(
          "HTTP \(httpResponse.statusCode) error for \(urlRequest.httpMethod ?? "GET") \(urlRequest.url?.absoluteString ?? "unknown"). Response body: \(responseBody)"
        )

        if httpResponse.statusCode == 401, let server, await server.canAttemptRefresh {
          await MainActor.run {
            server.expireAccessToken()
            server.status = .connectionError
          }
        } else if httpResponse.statusCode == 401 {
          await updateStatus(.authenticationError)
        } else {
          await updateStatus(.connectionError)
        }

        throw NetworkError.httpError(statusCode: httpResponse.statusCode, message: responseBody)
      }

      await updateStatus(.connected)

      let decodedValue: T
      if T.self == Data.self {
        decodedValue = data as! T
      } else if data.isEmpty {
        throw NetworkError.decodingError(URLError(.cannotDecodeContentData))
      } else {
        do {
          decodedValue = try decoder.decode(T.self, from: data)
        } catch {
          AppLogger.network.error(
            "Failed to decode \(T.self): \(error)"
          )

          if let decodingError = error as? DecodingError {
            switch decodingError {
            case .keyNotFound(let key, let context):
              AppLogger.network.error(
                "  Missing key: '\(key.stringValue)' at path: \(context.codingPath.map { $0.stringValue }.joined(separator: "."))"
              )
            case .typeMismatch(let type, let context):
              AppLogger.network.error(
                "  Type mismatch: expected \(type) at path: \(context.codingPath.map { $0.stringValue }.joined(separator: "."))"
              )
              AppLogger.network.error("  Context: \(context.debugDescription)")
            case .valueNotFound(let type, let context):
              AppLogger.network.error(
                "  Value not found: expected \(type) at path: \(context.codingPath.map { $0.stringValue }.joined(separator: "."))"
              )
              AppLogger.network.error("  Context: \(context.debugDescription)")
            case .dataCorrupted(let context):
              AppLogger.network.error(
                "  Data corrupted at path: \(context.codingPath.map { $0.stringValue }.joined(separator: "."))"
              )
              AppLogger.network.error("  Context: \(context.debugDescription)")
            @unknown default:
              AppLogger.network.error("  Unknown decoding error")
            }
          }

          throw NetworkError.decodingError(error)
        }
      }
      return NetworkResponse(value: decodedValue)
    } catch {
      if let urlError = error as? URLError, urlError.code != .cancelled {
        AppLogger.network.error("Network request failed: \(urlError.localizedDescription)")
        await updateStatus(.connectionError)
        if urlError.code == .notConnectedToInternet, let url = urlRequest.url, url.isIPAddress {
          throw NetworkError.localNetworkPermission
        }
      }
      throw error
    }
  }

  private func buildURLRequest<T: Decodable>(
    from request: NetworkRequest<T>
  ) async throws
    -> URLRequest
  {
    let serverURL = await server?.activeURL

    guard let baseURL = baseURL ?? serverURL else {
      throw NetworkError.invalidResponse
    }

    var url = baseURL.appendingPathComponent(request.path)

    if let query = request.query {
      var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
      components?.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
      if let updatedURL = components?.url {
        url = updatedURL
      }
    }

    var urlRequest = URLRequest(url: url)
    urlRequest.httpMethod = request.method.rawValue
    urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")

    for (key, value) in await headersProvider() {
      urlRequest.setValue(value, forHTTPHeaderField: key)
    }

    if let headers = request.headers {
      for (key, value) in headers {
        urlRequest.setValue(value, forHTTPHeaderField: key)
      }
    }

    if let timeout = request.timeout {
      urlRequest.timeoutInterval = timeout
    } else if self.baseURL == nil, let serverURL, serverURL.routeKind <= .lan {
      urlRequest.timeoutInterval = 10
    }

    if let body = request.body {
      urlRequest.httpBody = try JSONEncoder().encode(body)
    }

    return urlRequest
  }

  /// Session for large uploads: long timeouts and no Pulse proxy, so multi-GB bodies are not captured in logs.
  private static let uploadSession: URLSession = {
    let config = URLSessionConfiguration.default
    config.timeoutIntervalForRequest = 300
    config.timeoutIntervalForResource = 60 * 60 * 24
    config.httpAdditionalHeaders = ["User-Agent": userAgent]
    return URLSession(configuration: config)
  }()

  /// Streams a prepared request body from disk and reports bytes sent.
  ///
  /// Returns the response body and HTTP status code; callers decide how to interpret non-2xx responses.
  func upload(
    path: String,
    bodyFile: URL,
    contentType: String,
    onProgress: @escaping @Sendable (_ sent: Int64, _ total: Int64) -> Void
  ) async throws -> (data: Data, statusCode: Int) {
    let request = NetworkRequest<Data>(
      path: path,
      method: .post,
      headers: ["Content-Type": contentType],
      timeout: 300
    )
    let urlRequest = try await buildURLRequest(from: request)

    AppLogger.network.info("Uploading to: \(urlRequest.url?.absoluteString ?? "unknown")")

    let delegate = UploadProgressDelegate(onProgress: onProgress)
    let (data, response) = try await Self.uploadSession.upload(
      for: urlRequest,
      fromFile: bodyFile,
      delegate: delegate
    )

    guard let httpResponse = response as? HTTPURLResponse else {
      throw NetworkError.invalidResponse
    }

    if 200...299 ~= httpResponse.statusCode {
      await updateStatus(.connected)
    } else {
      AppLogger.network.error("Upload failed with HTTP \(httpResponse.statusCode)")
    }

    return (data, httpResponse.statusCode)
  }
}

private final class UploadProgressDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
  let onProgress: @Sendable (Int64, Int64) -> Void

  init(onProgress: @escaping @Sendable (Int64, Int64) -> Void) {
    self.onProgress = onProgress
  }

  func urlSession(
    _ session: URLSession,
    task: URLSessionTask,
    didSendBodyData bytesSent: Int64,
    totalBytesSent: Int64,
    totalBytesExpectedToSend: Int64
  ) {
    onProgress(totalBytesSent, totalBytesExpectedToSend)
  }
}

private extension URL {
  var isIPAddress: Bool {
    guard let host else { return false }
    if host.hasSuffix(".local") { return true }
    return host.allSatisfy({ $0.isNumber || $0 == "." || $0 == ":" })
  }
}

final class RedactedHosts: @unchecked Sendable {
  static let shared = RedactedHosts()

  private let lock = NSLock()
  private var hosts: [String] = []

  func update(hosts: [String]) {
    lock.lock()
    defer { lock.unlock() }
    self.hosts = hosts
  }

  func replacement(for host: String?) -> String {
    lock.lock()
    defer { lock.unlock() }

    guard let host, let index = hosts.firstIndex(of: host) else { return "abs.invalid" }
    return "abs.route\(index + 1)"
  }
}

extension URL {
  public var redacted: URL {
    var components = URLComponents(url: self, resolvingAgainstBaseURL: false)
    let host = components?.host
    components?.host = Self.redactedHost(for: host)
    components?.port = nil
    return components?.url ?? self
  }

  static func redactedHost(for host: String?) -> String {
    RedactedHosts.shared.replacement(for: host)
  }
}

extension String {
  public var redactingURLs: String {
    let pattern = #"https?://([^/\s:]+)(:\d+)?"#
    guard let regex = try? NSRegularExpression(pattern: pattern) else { return self }
    let range = NSRange(startIndex..<endIndex, in: self)
    var result = self
    let matches = regex.matches(in: self, range: range).reversed()
    for match in matches {
      guard let hostRange = Range(match.range(at: 1), in: result),
        let fullRange = Range(match.range, in: result)
      else { continue }
      let scheme = result[fullRange].hasPrefix("https") ? "https" : "http"
      let host = String(result[hostRange])
      let redactedHost = URL.redactedHost(for: host)
      result.replaceSubrange(fullRange, with: "\(scheme)://\(redactedHost)")
    }
    return result
  }
}
