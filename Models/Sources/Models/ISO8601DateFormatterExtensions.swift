import Foundation

extension ISO8601DateFormatter {
  public static var day: ISO8601DateFormatter {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = .withFullDate
    formatter.timeZone = .current
    return formatter
  }
}
