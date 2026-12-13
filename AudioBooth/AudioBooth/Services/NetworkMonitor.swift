import API
import Foundation
import Network

final class NetworkMonitor {
  static let shared = NetworkMonitor()

  static let didChange = Notification.Name("NetworkMonitorDidChange")

  private let monitor = NWPathMonitor()

  private(set) var isConnected = true
  private(set) var interfaceType: NWInterface.InterfaceType?

  private var periodicRouteCheckTask: Task<Void, Never>?
  private var backgroundRouteCheckTask: Task<Void, Never>?
  private var reconnectSyncTask: Task<Void, Never>?

  private init() {
    monitor.pathUpdateHandler = { [weak self] path in
      let wasConnected = self?.isConnected ?? true
      let isNowConnected = path.status == .satisfied
      self?.isConnected = isNowConnected

      let previousInterfaceType = self?.interfaceType
      let newInterfaceType: NWInterface.InterfaceType?

      if path.usesInterfaceType(.wifi) {
        newInterfaceType = .wifi
      } else if path.usesInterfaceType(.cellular) {
        newInterfaceType = .cellular
      } else if path.usesInterfaceType(.wiredEthernet) {
        newInterfaceType = .wiredEthernet
      } else if path.usesInterfaceType(.loopback) {
        newInterfaceType = .loopback
      } else if path.usesInterfaceType(.other) {
        newInterfaceType = .other
      } else {
        newInterfaceType = nil
      }

      self?.interfaceType = newInterfaceType

      if previousInterfaceType != nil,
        newInterfaceType != nil,
        previousInterfaceType != newInterfaceType
      {
        self?.onNetworkInterfaceChanged()
      }

      if previousInterfaceType != newInterfaceType {
        NotificationCenter.default.post(name: NetworkMonitor.didChange, object: nil)
      }

      self?.onPathChanged()

      let interfaceChanged =
        previousInterfaceType != nil && newInterfaceType != nil
        && previousInterfaceType != newInterfaceType
      if isNowConnected, !wasConnected || interfaceChanged {
        self?.onConnectivityRestored()
      }
    }
    monitor.start(queue: .main)
  }

  private func onConnectivityRestored() {
    reconnectSyncTask?.cancel()
    reconnectSyncTask = Task {
      try? await Task.sleep(for: .seconds(1))
      guard !Task.isCancelled, isConnected else { return }
      await Audiobookshelf.shared.authentication.server?.checkRoutes()
      guard !Task.isCancelled, isConnected, Audiobookshelf.shared.authentication.isAuthenticated else {
        return
      }
      SessionManager.shared.syncUnsyncedSessions(force: true)
    }
  }

  private func onNetworkInterfaceChanged() {
    guard let server = Audiobookshelf.shared.authentication.server else { return }

    if server.status == .connectionError {
      Task {
        _ = try? await Audiobookshelf.shared.libraries.fetch(serverID: server.id)
      }
    }
  }

  private func onPathChanged() {
    if periodicRouteCheckTask != nil {
      stopPeriodicRouteChecks()
      startPeriodicRouteChecks()
    } else {
      backgroundRouteCheckTask?.cancel()
      backgroundRouteCheckTask = Task {
        try? await Task.sleep(for: .seconds(1))
        guard !Task.isCancelled else { return }
        await Audiobookshelf.shared.authentication.server?.checkRoutes()
      }
    }
  }

  func startPeriodicRouteChecks() {
    guard periodicRouteCheckTask == nil else { return }
    periodicRouteCheckTask = Task {
      var delay: Duration = .seconds(60)
      try? await Task.sleep(for: .seconds(1))
      guard !Task.isCancelled else { return }
      await Audiobookshelf.shared.authentication.server?.checkRoutes()
      while !Task.isCancelled {
        try? await Task.sleep(for: delay)
        guard !Task.isCancelled, let server = Audiobookshelf.shared.authentication.server else { continue }
        let previousRoute = server.activeURL
        await server.checkRoutes()
        delay = server.activeURL != previousRoute ? .seconds(60) : min(delay * 2, .seconds(1800))
      }
    }
  }

  func stopPeriodicRouteChecks() {
    periodicRouteCheckTask?.cancel()
    periodicRouteCheckTask = nil
  }
}
