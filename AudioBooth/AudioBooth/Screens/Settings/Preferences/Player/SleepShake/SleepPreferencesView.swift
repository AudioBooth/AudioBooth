import SwiftUI

struct SleepPreferencesView: View {
  @Environment(\.appTheme) var theme
  @Environment(\.openURL) private var openURL
  @ObservedObject private var preferences = UserPreferences.shared
  @State private var isShowingNotificationsOffAlert = false

  private let durationOptions: [TimeInterval] = [300, 600, 900, 1200, 1800, 2700, 3600]
  private let chapterOptions: [Int] = [1, 2, 3]
  private let fadeOptions: [Double] = [0, 15, 30, 60]
  private let alarmFadeOptions: [Double] = [0, 5, 10, 15, 30, 60]

  private var autoSleepEnabled: Binding<Bool> {
    Binding(
      get: { preferences.autoTimerMode != .off },
      set: { isOn in
        preferences.autoTimerMode = isOn ? .duration(1800) : .off
      }
    )
  }

  private var durationSelection: Binding<AutoTimerMode> {
    Binding(
      get: {
        preferences.autoTimerMode == .off ? .duration(1800) : preferences.autoTimerMode
      },
      set: { preferences.autoTimerMode = $0 }
    )
  }

  var body: some View {
    Form {
      Section {
        Toggle(isOn: autoSleepEnabled) {
          PreferenceRow(
            systemImage: "moon",
            tint: .purple,
            title: "Auto Sleep",
            subtitle: "Start a timer automatically while playing."
          )
        }
        .listRowBackground(theme.colors.background.card)

        if preferences.autoTimerMode != .off {
          Picker(selection: durationSelection) {
            ForEach(durationOptions, id: \.self) { seconds in
              Text(durationLabel(seconds)).tag(AutoTimerMode.duration(seconds))
            }
            ForEach(chapterOptions, id: \.self) { count in
              Text(chapterLabel(count)).tag(AutoTimerMode.chapters(count))
            }
          } label: {
            Text("Default Duration")
              .font(.subheadline)
              .fontWeight(.medium)
          }
          .listRowBackground(theme.colors.background.card)

          VStack(alignment: .leading, spacing: 12) {
            Text("Start During")
              .font(.subheadline)
              .fontWeight(.medium)
            AutoTimerTriggerRow(selection: $preferences.autoTimerTrigger)
            if preferences.autoTimerTrigger != .timeWindow {
              Text(
                "Add AudioBooth to any Focus under Settings → Focus → Focus Filters. The timer starts whenever that Focus is on."
              )
              .font(.caption)
              .foregroundStyle(.secondary)
            }
          }
          .listRowBackground(theme.colors.background.card)

          if preferences.autoTimerTrigger != .focus {
            HStack {
              Text("Time Window")
                .font(.subheadline)
                .fontWeight(.medium)
              Spacer()
              TimePicker(minutesSinceMidnight: $preferences.autoTimerWindowStart)
              Text(verbatim: "–")
                .foregroundStyle(.secondary)
              TimePicker(minutesSinceMidnight: $preferences.autoTimerWindowEnd)
            }
            .listRowBackground(theme.colors.background.card)
          }

          Picker(selection: $preferences.timerFadeOut) {
            ForEach(fadeOptions, id: \.self) { value in
              Text(fadeLabel(value)).tag(value)
            }
          } label: {
            VStack(alignment: .leading, spacing: 2) {
              Text("Audio Fade Out")
                .font(.subheadline)
                .fontWeight(.medium)
              Text("Gentle fade before stopping")
                .font(.caption)
                .foregroundStyle(.secondary)
            }
          }
          .listRowBackground(theme.colors.background.card)
        }

        VStack(alignment: .leading, spacing: 12) {
          Text("Playback Pause Behavior")
            .font(.subheadline)
            .fontWeight(.medium)
          TimerPauseBehaviorRow(selection: $preferences.timerPauseBehavior)
          Text(preferences.timerPauseBehavior.explanation)
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .listRowBackground(theme.colors.background.card)

        Toggle(isOn: $preferences.timerEndNotification) {
          PreferenceRow(
            systemImage: "bell",
            tint: .orange,
            title: "Notify When Timer Ends",
            subtitle: "Sends a notification when the timer ends, useful for Shortcuts automations."
          )
        }
        .listRowBackground(theme.colors.background.card)
        .onChange(of: preferences.timerEndNotification) { _, isOn in
          guard isOn else { return }
          Task {
            let service = TimerNotificationService()
            if await service.isDenied() {
              preferences.timerEndNotification = false
              isShowingNotificationsOffAlert = true
            } else if await !service.requestAuthorizationIfNeeded() {
              preferences.timerEndNotification = false
            }
          }
        }
        .alert("Notifications Are Off", isPresented: $isShowingNotificationsOffAlert) {
          Button("Cancel", role: .cancel) {}
          Button("Open Settings") {
            if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
              openURL(url)
            }
          }
        } message: {
          Text("Allow notifications for AudioBooth in Settings to get notified when the sleep timer ends.")
        }
      } header: {
        Text("Sleep Timer")
      }

      Section {
        VStack(alignment: .leading, spacing: 12) {
          Text("Shake Sensitivity")
            .font(.subheadline)
            .fontWeight(.medium)
          ShakeSensitivityRow(selection: $preferences.shakeSensitivity)
        }
        .listRowBackground(theme.colors.background.card)
      } header: {
        Text("Shake to Reset")
      } footer: {
        Text("Shake your phone during playback to reset the timer.")
          .font(.caption)
      }

      Section {
        Picker(selection: $preferences.alarmFadeOut) {
          ForEach(alarmFadeOptions, id: \.self) { value in
            Text(alarmFadeLabel(value)).tag(value)
          }
        } label: {
          VStack(alignment: .leading, spacing: 2) {
            Text("Audio Fade Out")
              .font(.subheadline)
              .fontWeight(.medium)
            Text("Gentle fade before alerting")
              .font(.caption)
              .foregroundStyle(.secondary)
          }
        }
        .listRowBackground(theme.colors.background.card)
      } header: {
        Text("Alarm")
      }
    }
    .scrollContentBackground(.hidden)
    .background(theme.colors.background.page.ignoresSafeArea())
    .navigationTitle("Sleep Timer and Alarm")
  }

  private func durationLabel(_ seconds: TimeInterval) -> String {
    Duration.seconds(seconds).formatted(.units(allowed: [.minutes], width: .abbreviated))
  }

  private func chapterLabel(_ count: Int) -> String {
    count == 1 ? String(localized: "End of chapter") : String(localized: "End of \(count) chapters")
  }

  private func fadeLabel(_ value: Double) -> String {
    if value == 0 { return String(localized: "Off") }
    return Duration.seconds(value).formatted(.units(allowed: [.seconds], width: .abbreviated))
  }

  private func alarmFadeLabel(_ value: Double) -> String {
    if value == 0 {
      return String(localized: "No Fade")
    }
    return Duration.seconds(value).formatted()
  }
}

private struct AutoTimerTriggerRow: View {
  @Binding var selection: AutoTimerTrigger

  var body: some View {
    HStack(spacing: 8) {
      ForEach(AutoTimerTrigger.allCases, id: \.self) { trigger in
        Button {
          selection = trigger
        } label: {
          Text(trigger.displayText)
            .font(.subheadline)
            .fontWeight(.semibold)
            .foregroundStyle(selection == trigger ? Color.white : Color.primary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(
              RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(selection == trigger ? Color.accentColor : Color.gray.opacity(0.12))
            )
        }
        .buttonStyle(.plain)
      }
    }
  }
}

private struct TimerPauseBehaviorRow: View {
  @Binding var selection: TimerPauseBehavior

  var body: some View {
    HStack(spacing: 8) {
      ForEach(TimerPauseBehavior.allCases, id: \.self) { behavior in
        Button {
          selection = behavior
        } label: {
          Text(behavior.displayText)
            .font(.subheadline)
            .fontWeight(.semibold)
            .foregroundStyle(selection == behavior ? Color.white : Color.primary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(
              RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(selection == behavior ? Color.accentColor : Color.gray.opacity(0.12))
            )
        }
        .buttonStyle(.plain)
      }
    }
  }
}

private struct ShakeSensitivityRow: View {
  @Binding var selection: ShakeSensitivity

  private let order: [ShakeSensitivity] = [.off, .low, .medium, .high]

  var body: some View {
    HStack(spacing: 8) {
      ForEach(order, id: \.self) { level in
        Button {
          selection = level
        } label: {
          Text(level.displayText)
            .font(.subheadline)
            .fontWeight(.semibold)
            .foregroundStyle(selection == level ? Color.white : Color.primary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(
              RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(selection == level ? Color.accentColor : Color.gray.opacity(0.12))
            )
        }
        .buttonStyle(.plain)
      }
    }
  }
}

private struct TimePicker: View {
  @Binding var minutesSinceMidnight: Int

  private var date: Binding<Date> {
    Binding(
      get: {
        let calendar = Calendar.current
        let hours = minutesSinceMidnight / 60
        let minutes = minutesSinceMidnight % 60
        return calendar.date(bySettingHour: hours, minute: minutes, second: 0, of: Date()) ?? Date()
      },
      set: { newDate in
        let calendar = Calendar.current
        let hour = calendar.component(.hour, from: newDate)
        let minute = calendar.component(.minute, from: newDate)
        minutesSinceMidnight = hour * 60 + minute
      }
    )
  }

  var body: some View {
    DatePicker(selection: date, displayedComponents: .hourAndMinute) {}
      .labelsHidden()
  }
}

#Preview {
  NavigationStack {
    SleepPreferencesView()
  }
}
