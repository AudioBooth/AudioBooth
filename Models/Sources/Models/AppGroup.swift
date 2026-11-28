import Foundation

public enum AppGroup {
  public static let identifier: String =
    Bundle.main.object(forInfoDictionaryKey: "AppGroupIdentifier") as? String ?? "group.me.jgrenier.audioBS"
}
