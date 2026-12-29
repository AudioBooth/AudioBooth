import API
import Combine
import Foundation
import SwiftUI

class DeepLinkManager: ObservableObject {
  static let shared = DeepLinkManager()

  @Published var pendingExportConnection: ExportConnection?
  @Published var pendingDestination: NavigationDestination?
  @Published private(set) var isImportingConnection = false

  private init() {}

  func handleDeepLink(_ url: URL) {
    guard
      ["audiobooth", "audiobs"].contains(url.scheme),
      let components = URLComponents(url: url, resolvingAgainstBaseURL: true)
    else { return }

    switch components.host {
    case "play":
      handlePlayDeepLink(components)
    case "open":
      handleOpenDeepLink(components)
    case "details":
      handleDetailsDeepLink(components)
    case "connection":
      handleConnectionDeepLink(url)
    default:
      break
    }
  }

  private func handlePlayDeepLink(_ components: URLComponents) {
    let bookID = String(components.path.dropFirst())
    let playerManager = PlayerManager.shared

    Task {
      await playerManager.play(bookID)
    }
  }

  private func handleOpenDeepLink(_ components: URLComponents) {
    let bookID = String(components.path.dropFirst())
    let playerManager = PlayerManager.shared

    Task {
      await playerManager.open(bookID)
    }
  }

  private func handleDetailsDeepLink(_ components: URLComponents) {
    let bookID = String(components.path.dropFirst())
    guard !bookID.isEmpty, Audiobookshelf.shared.authentication.isAuthenticated else { return }

    let playerManager = PlayerManager.shared
    playerManager.isShowingFullPlayer = false
    playerManager.isQueuePresented = false
    playerManager.reader = nil

    pendingDestination = .book(id: bookID)
  }

  private func handleConnectionDeepLink(_ url: URL) {
    guard let exportConnection = Self.decodeConnectionDeepLink(url) else {
      Toast(error: "Invalid connection link").show()
      return
    }

    Toast(message: "Testing shared connection...").show()
    isImportingConnection = true
    Task {
      await validateAndImportConnection(exportConnection)
      isImportingConnection = false
    }
  }

  private func validateAndImportConnection(_ exportConnection: ExportConnection) async {
    do {
      _ = try await Audiobookshelf.shared.networkDiscovery.fetchServerStatus(
        serverURL: exportConnection.url,
        headers: exportConnection.headers
      )
    } catch {
      Toast(error: "Could not reach server with the shared URL and headers").show()
      return
    }

    guard let token = exportConnection.token else {
      pendingExportConnection = exportConnection
      return
    }

    do {
      let connectionID = try await Audiobookshelf.shared.authentication.loginWithJWT(
        serverURL: exportConnection.url,
        token: token,
        customHeaders: exportConnection.headers,
        alias: exportConnection.alias
      )
      try? await Audiobookshelf.shared.switchToServer(connectionID)
      Toast(success: "Connection imported successfully").show()
    } catch {
      Toast(error: "Server reachable, but Audiobookshelf credentials failed").show()
      pendingExportConnection = exportConnection
    }
  }

  static func createConnectionDeepLink(from connection: Connection, includeToken: Bool = false) -> URL? {
    let encoder = JSONEncoder()
    guard
      let connection = ExportConnection(connection, includeToken: includeToken),
      let data = try? encoder.encode(connection),
      let base64 = data.base64EncodedString()
        .addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)
    else {
      return nil
    }

    return URL(string: "audiobooth://connection/\(base64)")
  }

  static func decodeConnectionDeepLink(_ url: URL) -> ExportConnection? {
    guard url.scheme == "audiobooth" || url.scheme == "audiobs",
      let components = URLComponents(url: url, resolvingAgainstBaseURL: true),
      components.host == "connection",
      let data = Data(base64Encoded: String(components.path.dropFirst()))
    else {
      return nil
    }

    return try? JSONDecoder().decode(ExportConnection.self, from: data)
  }
}

extension DeepLinkManager {
  public struct ExportConnection: Codable, Sendable, Equatable, Identifiable {
    public let url: URL
    public let token: String?
    public let headers: [String: String]
    public let alias: String?

    public var id: URL { url }

    init?(_ connection: Connection, includeToken: Bool = false) {
      url = connection.serverURL
      headers = connection.customHeaders
      alias = connection.alias

      if includeToken {
        switch connection.token {
        case .bearer(_, let refreshToken, _, _):
          token = refreshToken
        case .apiKey(let key):
          token = key
        case .legacy:
          return nil
        }
      } else {
        token = nil
      }
    }
  }
}

struct DeepLinkHandlerModifier: ViewModifier {
  @ObservedObject private var deepLinkManager = DeepLinkManager.shared

  func body(content: Content) -> some View {
    content
      .onOpenURL { url in
        DeepLinkManager.shared.handleDeepLink(url)
      }
      .sheet(item: $deepLinkManager.pendingExportConnection) { exportConnection in
        ServerListPage(model: ServerListModel(pendingExportConnection: exportConnection))
      }
  }
}

extension View {
  func handleDeepLinks() -> some View {
    modifier(DeepLinkHandlerModifier())
  }
}
