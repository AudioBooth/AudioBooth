import Foundation
import Logging

enum AppLogger {
  static let session = Logger(label: "session")
  static let player = Logger(label: "player")
  static let general = Logger(label: "general")
  static let authentication = Logger(label: "authentication")

  static func bootstrap() {
    LoggingSystem.bootstrap { label in
      var handler = StreamLogHandler.standardOutput(label: label)
      handler.logLevel = .debug
      return handler
    }
  }
}
