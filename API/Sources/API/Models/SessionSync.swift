import Foundation

public struct SessionSync: Codable, Sendable {
  public let id: String
  public let libraryItemId: String
  public let episodeId: String?
  public let mediaType: String
  public let duration: TimeInterval
  public let startTime: TimeInterval
  public let currentTime: TimeInterval
  public let timeListening: TimeInterval?
  public let playMethod: Int?
  public let mediaPlayer: String?
  public let displayTitle: String?
  public let displayAuthor: String?
  public let deviceInfo: DeviceInfo
  public let startedAt: Int
  public let updatedAt: Int

  public struct DeviceInfo: Codable, Sendable {
    public let deviceId: String?
    public let clientVersion: String?
    public let clientName: String?
    public let manufacturer: String?
    public let model: String?

    public init(
      deviceID: String,
      clientName: String,
      model: String?
    ) {
      self.deviceId = deviceID

      if let infoDictionary = Bundle.main.infoDictionary,
        let version = infoDictionary["CFBundleShortVersionString"] as? String,
        let build = infoDictionary["CFBundleVersion"] as? String
      {
        self.clientVersion = "\(version) (\(build))"
      } else {
        self.clientVersion = nil
      }
      self.clientName = clientName
      self.manufacturer = "Apple"
      self.model = model
    }
  }

  public init(
    id: String,
    libraryItemId: String,
    episodeId: String? = nil,
    mediaType: String = "book",
    duration: TimeInterval,
    startTime: TimeInterval,
    currentTime: TimeInterval,
    timeListening: TimeInterval,
    startedAt: Int,
    updatedAt: Int,
    displayTitle: String? = nil,
    displayAuthor: String? = nil,
    deviceInfo: DeviceInfo
  ) {
    self.id = id
    self.libraryItemId = libraryItemId
    self.episodeId = episodeId
    self.mediaType = mediaType
    self.duration = duration
    self.startTime = startTime
    self.currentTime = currentTime
    self.timeListening = timeListening
    self.playMethod = 3
    self.mediaPlayer = "ios"
    self.displayTitle = displayTitle
    self.displayAuthor = displayAuthor
    self.deviceInfo = deviceInfo
    self.startedAt = startedAt
    self.updatedAt = updatedAt
  }
}
