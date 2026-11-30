import Foundation

extension UserDefaults {
  public static var appGroup: UserDefaults {
    guard
      let identifier = Bundle.main.object(forInfoDictionaryKey: "AppGroupIdentifier") as? String,
      let defaults = UserDefaults(suiteName: identifier)
    else {
      fatalError("Unable to create app group UserDefaults")
    }
    return defaults
  }
}

extension FileManager {
  public var appGroupContainerURL: URL? {
    guard let identifier = Bundle.main.object(forInfoDictionaryKey: "AppGroupIdentifier") as? String else {
      fatalError("AppGroupIdentifier is missing from Info.plist")
    }
    return containerURL(forSecurityApplicationGroupIdentifier: identifier)
  }
}
