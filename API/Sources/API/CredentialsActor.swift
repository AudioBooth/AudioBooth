import Foundation

actor CredentialsActor {
  private var refreshTask: Task<Credentials, Error>?
  private weak var server: Server?

  private var consecutiveFailures: Int = 0
  private var nextRetryAt: Date?

  init(server: Server) {
    self.server = server
  }

  func credentials(policy: Credentials.Policy) async throws -> Credentials {
    guard let server else {
      throw Audiobookshelf.AudiobookshelfError.networkError("No server")
    }

    let currentToken = await server.token

    if let refreshTask {
      return try await refreshTask.value
    }

    guard case .bearer(let accessToken, let refreshToken, let expiresAt, _) = currentToken else {
      return currentToken
    }

    let currentTime = Date().timeIntervalSince1970

    if currentTime < (expiresAt - policy.minimumValidity) {
      return currentToken
    }

    let isStillUsable = currentTime < (expiresAt - Credentials.Policy.default.minimumValidity)

    if refreshToken.isEmpty {
      if isStillUsable { return currentToken }
      throw Audiobookshelf.AudiobookshelfError.networkError(
        "Refresh token is no longer valid, re-authentication required"
      )
    }

    if let nextRetryAt, Date() < nextRetryAt {
      if isStillUsable { return currentToken }
      throw Audiobookshelf.AudiobookshelfError.networkError(
        "Token refresh temporarily unavailable, retrying later"
      )
    }

    let task = Task<Credentials, Error> { [server] in
      do {
        return try await Audiobookshelf.shared.authentication.refreshToken(for: server)
      } catch {
        if let fallback = await self.handleError(error) {
          return fallback
        }
        throw error
      }
    }

    refreshTask = task
    defer { refreshTask = nil }

    do {
      let credentials = try await task.value
      consecutiveFailures = 0
      nextRetryAt = nil
      return credentials
    } catch {
      if isStillUsable, case .bearer(accessToken, _, _, _) = await server.token {
        return currentToken
      }
      throw error
    }
  }

  private func handleError(_ error: Error) async -> Credentials? {
    if case NetworkError.httpError(let statusCode, _) = error,
      statusCode == 401 || statusCode == 403
    {
      consecutiveFailures = 0
      nextRetryAt = nil
      return await MainActor.run { [weak server] () -> Credentials? in
        guard let server else { return nil }
        if case .bearer(_, _, _, .some(let legacyToken)) = server.token, !legacyToken.isEmpty {
          let fallback = Credentials.legacy(token: legacyToken)
          Audiobookshelf.shared.authentication.updateToken(server.id, token: fallback)
          return fallback
        }
        let cleared = Credentials.bearer(accessToken: "", refreshToken: "", expiresAt: 0, legacyToken: nil)
        Audiobookshelf.shared.authentication.updateToken(server.id, token: cleared)
        server.status = .authenticationError
        return nil
      }
    }

    consecutiveFailures += 1
    let delay = min(60, pow(2.0, Double(consecutiveFailures)))
    nextRetryAt = Date().addingTimeInterval(delay)
    return nil
  }
}
