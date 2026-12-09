import Foundation
import Network

public enum RouteKind: Comparable, Sendable {
  case loopback
  case lan
  case tailscale
  case remote
}

extension URL {
  public var routeKind: RouteKind {
    guard let host = host?.lowercased() else { return .remote }

    if let address = IPv4Address(host) {
      if address.isLoopback { return .loopback }
      let bytes = [UInt8](address.rawValue)
      switch (bytes[0], bytes[1]) {
      case (10, _), (192, 168), (169, 254), (172, 16...31): return .lan
      case (100, 64...127): return .tailscale
      default: return .remote
      }
    }

    if host == "localhost" { return .loopback }
    if host.hasSuffix(".local") { return .lan }
    if host.hasSuffix(".ts.net") { return .tailscale }
    return .remote
  }

  var routeProbeTimeout: TimeInterval {
    routeKind <= .lan ? 3 : 15
  }
}

extension Array where Element == URL {
  public func insertingRoute(_ route: URL) -> [URL] {
    guard !contains(route) else { return self }
    var routes = self
    let index = routes.firstIndex { $0.routeKind > route.routeKind } ?? routes.endIndex
    routes.insert(route, at: index)
    return routes
  }
}
