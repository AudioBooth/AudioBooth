import Foundation
import UserNotifications

final class TimerNotificationService {
  private let center = UNUserNotificationCenter.current()
  private let alarmIdentifier = "playerAlarm"
  private let timerEndedIdentifier = "sleepTimerEnded"
  let soundFileName = "alarm_tone.wav"

  init() {}

  func isDenied() async -> Bool {
    await center.notificationSettings().authorizationStatus == .denied
  }

  func requestAuthorizationIfNeeded() async -> Bool {
    let settings = await center.notificationSettings()
    if settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional {
      return true
    }

    if settings.authorizationStatus == .denied {
      return false
    }

    do {
      return try await center.requestAuthorization(options: [.alert, .sound, .badge])
    } catch {
      return false
    }
  }

  func scheduleAlarm(triggerDate: Date) async {
    cancelAlarm()

    let interval = max(1, triggerDate.timeIntervalSinceNow)
    let content = UNMutableNotificationContent()
    content.title = String(localized: "Alarm")
    content.body = String(localized: "AudioBooth alarm")
    content.sound = UNNotificationSound(
      named: UNNotificationSoundName(rawValue: soundFileName)
    )

    let request = UNNotificationRequest(
      identifier: alarmIdentifier,
      content: content,
      trigger: UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
    )

    try? await center.add(request)
  }

  func cancelAlarm() {
    center.removePendingNotificationRequests(withIdentifiers: [alarmIdentifier])
    center.removeDeliveredNotifications(withIdentifiers: [alarmIdentifier])
  }

  func postTimerEnded() {
    let content = UNMutableNotificationContent()
    content.title = String(localized: "Sleep timer ended")

    let request = UNNotificationRequest(identifier: timerEndedIdentifier, content: content, trigger: nil)
    center.add(request)
  }
}
