import Foundation

extension DateFormatter {
  /// Formatter for the "yyyy-MM-dd" days used as keys in the listening stats sent by the server.
  ///
  /// The server always uses Gregorian dates, so the calendar and digits of the device must not be used here.
  public static var statsDay: DateFormatter {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd"
    return formatter
  }
}
