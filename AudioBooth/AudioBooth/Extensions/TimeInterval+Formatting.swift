import Foundation

extension TimeInterval {
  var formattedPosition: String {
    Duration.seconds(self).formatted(.time(pattern: .hourMinuteSecond(padHourToLength: 2)))
  }

  var formattedTimeRemaining: String {
    let formatted =
      Duration.seconds(self)
      .formatted(.units(allowed: [.hours, .minutes], width: .narrow))

    return String(localized: "\(formatted) remaining")
  }

  var accessibilityTimeRemaining: String {
    let formatted =
      Duration.seconds(self)
      .formatted(.units(allowed: [.hours, .minutes], width: .wide))

    return String(localized: "\(formatted) remaining")
  }

  var formattedTimeLeft: String {
    let formatted =
      Duration.seconds(self)
      .formatted(.units(allowed: [.hours, .minutes], width: .narrow))

    return String(localized: "\(formatted) left")
  }
}
