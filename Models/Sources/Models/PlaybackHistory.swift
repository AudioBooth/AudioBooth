import Foundation
import SwiftData

@Model
public final class PlaybackHistory {
  public var id: String
  public var itemID: String
  public var actionType: String
  public var title: String?
  public var position: TimeInterval
  public var fromPosition: TimeInterval?
  public var timestamp: Date

  public init(
    id: String = UUID().uuidString,
    itemID: String,
    actionType: ActionType,
    title: String?,
    position: TimeInterval,
    fromPosition: TimeInterval? = nil,
    timestamp: Date = Date()
  ) {
    self.id = id
    self.itemID = itemID
    self.actionType = actionType.rawValue
    self.title = title
    self.position = position
    self.fromPosition = fromPosition
    self.timestamp = timestamp
  }

  public var action: ActionType {
    ActionType(rawValue: actionType) ?? .play
  }
}

extension PlaybackHistory {
  public enum ActionType: String, CaseIterable {
    case play
    case pause
    case seek
    case sync
    case chapter
    case timerStarted
    case timerCompleted
    case timerExtended
  }
}

@MainActor
extension PlaybackHistory {
  public static func fetch(itemID: String) throws -> [PlaybackHistory] {
    let context = ModelContextProvider.shared.context
    let predicate = #Predicate<PlaybackHistory> { history in
      history.itemID == itemID
    }
    let descriptor = FetchDescriptor<PlaybackHistory>(
      predicate: predicate,
      sortBy: [SortDescriptor(\.timestamp, order: .reverse)]
    )
    return try context.fetch(descriptor)
  }

  public static func record(
    itemID: String,
    action: ActionType,
    title: String? = nil,
    position: TimeInterval,
    from fromPosition: TimeInterval? = nil
  ) {
    let context = ModelContextProvider.shared.context

    if let lastEntry,
      lastEntry.itemID == itemID,
      lastEntry.action == action,
      lastEntry.fromPosition != position,
      Date().timeIntervalSince(lastEntry.timestamp) < 10
    {
      lastEntry.title = title
      lastEntry.position = position
      lastEntry.fromPosition = lastEntry.fromPosition ?? fromPosition
      lastEntry.timestamp = Date()
      try? context.save()
      return
    }

    let entry = PlaybackHistory(
      itemID: itemID,
      actionType: action,
      title: title,
      position: position,
      fromPosition: fromPosition
    )
    context.insert(entry)
    try? context.save()
    lastEntry = entry
  }

  private static var lastEntry: PlaybackHistory?
}
