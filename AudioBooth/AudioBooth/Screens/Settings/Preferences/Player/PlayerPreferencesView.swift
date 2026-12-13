import SwiftUI

struct PlayerPreferencesView: View {
  @Environment(\.appTheme) var theme
  @ObservedObject var preferences = UserPreferences.shared

  var body: some View {
    Form {
      Section {
        NarrationSpeedCard(speed: $preferences.defaultPlaybackSpeed)
          .listRowInsets(EdgeInsets())
          .listRowBackground(theme.colors.background.card)

        Toggle(isOn: $preferences.timeRemainingAdjustsWithSpeed) {
          PreferenceRow(
            systemImage: "clock.arrow.circlepath",
            tint: .orange,
            title: "Adjusts Time Remaining",
            subtitle: "Time displays scale with speed"
          )
        }
        .listRowBackground(theme.colors.background.card)

        Toggle(isOn: $preferences.chapterProgressionAdjustsWithSpeed) {
          PreferenceRow(
            systemImage: "slider.horizontal.below.rectangle",
            tint: .pink,
            title: "Adjusts Chapter Progression",
            subtitle: "Chapter time displays scale with speed"
          )
        }
        .listRowBackground(theme.colors.background.card)
      } header: {
        Text("Narration Speed")
      }

      Section {
        Toggle(isOn: $preferences.openPlayerOnLaunch) {
          PreferenceRow(
            systemImage: "play.circle",
            tint: .green,
            title: "Open Player on Launch",
            subtitle: "Skip the home screen on reopen"
          )
        }
        .listRowBackground(theme.colors.background.card)

        Toggle(isOn: $preferences.assistedPlayer) {
          PreferenceRow(
            systemImage: "hand.tap",
            tint: .mint,
            title: "Assisted Player",
            subtitle: "Large play and skip buttons only"
          )
        }
        .listRowBackground(theme.colors.background.card)

        Toggle(isOn: $preferences.keepScreenAwakeInPlayer) {
          PreferenceRow(
            systemImage: "sun.max",
            tint: .yellow,
            title: "Keep Screen Awake",
            subtitle: "Prevent auto-lock while the player is open"
          )
        }
        .listRowBackground(theme.colors.background.card)

        Toggle(isOn: $preferences.mixWithOtherAudio) {
          PreferenceRow(
            systemImage: "speaker.wave.2",
            tint: .blue,
            title: "Mix with Other Audio",
            subtitle: "Play alongside music from other apps"
          )
        }
        .listRowBackground(theme.colors.background.card)

        Toggle(isOn: $preferences.pauseAtZeroVolume) {
          PreferenceRow(
            systemImage: "speaker.slash",
            tint: .red,
            title: "Pause at Zero Volume",
            subtitle: "Pause when muted and raise the volume when playing"
          )
        }
        .listRowBackground(theme.colors.background.card)

        Toggle(isOn: $preferences.positionSyncOffers) {
          PreferenceRow(
            systemImage: "book.pages",
            tint: .orange,
            title: "Offer to Catch Up",
            subtitle: "Suggest skipping ahead when you've read further than you've listened"
          )
        }
        .listRowBackground(theme.colors.background.card)

        Picker(selection: $preferences.autoFinishThreshold) {
          Text("At End").tag(0.0)
          Text("10 seconds").tag(10.0)
          Text("30 seconds").tag(30.0)
          Text("1 minute").tag(60.0)
          Text("2 minutes").tag(120.0)
          Text("5 minutes").tag(300.0)
        } label: {
          PreferenceRow(
            systemImage: "checkmark.circle",
            tint: .green,
            title: "Auto-Finish Threshold",
            subtitle: "Mark finished when remaining time is within this limit"
          )
        }
        .listRowBackground(theme.colors.background.card)

        #if !targetEnvironment(macCatalyst)
        Toggle(isOn: $preferences.showCastButton) {
          PreferenceRow(
            systemImage: "tv.and.mediabox",
            tint: .indigo,
            title: "Chromecast Button",
            subtitle: "Show the cast button in the player"
          )
        }
        .listRowBackground(theme.colors.background.card)
        #endif
      } header: {
        Text("Behavior")
      }

      Section {
        NavigationLink {
          UpNextPreferencesView()
        } label: {
          PreferenceRow(
            systemImage: "forward.end.alt",
            tint: .teal,
            title: "Up Next",
            subtitle: "Queue and Smart Continue"
          )
        }
        .listRowBackground(theme.colors.background.card)

        NavigationLink {
          ControlsLayoutPreferencesView()
        } label: {
          PreferenceRow(
            systemImage: "slider.horizontal.3",
            tint: .orange,
            title: Text("Controls & Layout"),
            subtitle: controlsLayoutSubtitle
          )
        }
        .listRowBackground(theme.colors.background.card)

        NavigationLink {
          SkipRewindPreferencesView()
        } label: {
          PreferenceRow(
            systemImage: "gobackward",
            tint: .orange,
            title: "Skip & Smart Rewind",
            subtitle:
              "Back \(Int(preferences.skipBackwardInterval))s · Forward \(Int(preferences.skipForwardInterval))s"
          )
        }
        .listRowBackground(theme.colors.background.card)

        NavigationLink {
          SleepPreferencesView()
        } label: {
          PreferenceRow(
            systemImage: "moon",
            tint: .purple,
            title: Text("Sleep Timer & Alarm"),
            subtitle: sleepShakeSubtitle
          )
        }
        .listRowBackground(theme.colors.background.card)

        NavigationLink {
          PlaybackDisplayPreferencesView()
        } label: {
          PreferenceRow(
            systemImage: "play.square",
            tint: .indigo,
            title: Text("Playback Display"),
            subtitle: playbackDisplaySubtitle
          )
        }
        .listRowBackground(theme.colors.background.card)

        NavigationLink {
          LockScreenPreferencesView()
        } label: {
          PreferenceRow(
            systemImage: "lock",
            tint: .blue,
            title: "Lock Screen",
            subtitle: preferences.lockScreenNextPreviousUsesChapters ? "Skip by chapters" : "Skip by seconds"
          )
        }
        .listRowBackground(theme.colors.background.card)
      } header: {
        Text("Configure")
      }
    }
    .scrollContentBackground(.hidden)
    .background(theme.colors.background.page.ignoresSafeArea())
    .navigationTitle("Player")
  }

  private var controlsLayoutSubtitle: Text {
    let enabled = preferences.playerControls
    let extraCount = max(PlayerControl.allCases.count - 3, 0)
    let names = enabled.prefix(3).map { String(localized: $0.displayName) }.joined(separator: ", ")
    return Text(verbatim: extraCount > 0 ? "\(names) +\(extraCount)" : names)
  }

  private var sleepShakeSubtitle: Text {
    let sensitivity = String(localized: preferences.shakeSensitivity.displayText)
    switch preferences.autoTimerMode {
    case .off: return Text("Sensitivity: \(sensitivity)")
    case .duration(let s):
      let mins = Int(s / 60)
      return Text("\(mins) min · \(sensitivity)")
    case .chapters(let n):
      return Text("\(n) chapter \(sensitivity)")
    }
  }

  private var playbackDisplaySubtitle: Text {
    Text(preferences.playerOrientation.displayText)
  }
}

private struct NarrationSpeedCard: View {
  @Binding var speed: Double

  private var presets: [Double] {
    UserDefaults.standard.array(forKey: "speedPresets") as? [Double] ?? [0.7, 1.0, 1.2, 1.5, 1.7, 2.0]
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack(alignment: .top) {
        VStack(alignment: .leading, spacing: 4) {
          Text("Default for new books")
            .font(.subheadline)
            .foregroundStyle(.secondary)
          HStack(alignment: .firstTextBaseline, spacing: 2) {
            Text(speed, format: .number.precision(.fractionLength(2)))
              .font(.system(size: 44, weight: .bold))
              .foregroundStyle(Color.accentColor)
            Text(verbatim: "×")
              .font(.title3)
              .fontWeight(.bold)
              .foregroundStyle(Color.accentColor)
          }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Default narration speed")
        .accessibilityValue(Text(verbatim: "\(speed.formatted(.number.precision(.fractionLength(2))))×"))
        .accessibilityAdjustableAction { direction in
          switch direction {
          case .increment: speed = min(3.5, (speed + 0.05).rounded(toPlaces: 2))
          case .decrement: speed = max(0.5, (speed - 0.05).rounded(toPlaces: 2))
          @unknown default: break
          }
        }
        Spacer()
        VStack(spacing: 8) {
          stepperButton(systemImage: "plus", tint: Color.accentColor, foreground: .white) {
            speed = min(3.5, (speed + 0.05).rounded(toPlaces: 2))
          }
          stepperButton(systemImage: "minus", tint: Color.gray.opacity(0.15), foreground: .primary) {
            speed = max(0.5, (speed - 0.05).rounded(toPlaces: 2))
          }
        }
        .accessibilityHidden(true)
      }

      HStack(spacing: 6) {
        ForEach(presets, id: \.self) { value in
          presetChip(value)
        }
      }
      .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
      .accessibilityHidden(true)
    }
    .padding(16)
  }

  private func presetChip(_ value: Double) -> some View {
    let isSelected = abs(speed - value) < 0.001
    return Button {
      speed = value
    } label: {
      Text(value, format: .number.precision(.fractionLength(2)))
        .font(.subheadline)
        .fontWeight(.semibold)
        .foregroundStyle(isSelected ? Color.white : Color.primary)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(
          RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(isSelected ? Color.black : Color.gray.opacity(0.12))
        )
        .contentShape(.rect)
    }
    .buttonStyle(.plain)
  }

  private func stepperButton(
    systemImage: String,
    tint: Color,
    foreground: Color,
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      RoundedRectangle(cornerRadius: 12, style: .continuous)
        .fill(tint)
        .frame(width: 50, height: 44)
        .overlay(
          Image(systemName: systemImage)
            .font(.system(size: 18, weight: .bold))
            .foregroundStyle(foreground)
        )
        .contentShape(.rect)
    }
    .buttonStyle(.plain)
  }
}

private extension Double {
  func rounded(toPlaces places: Int) -> Double {
    let factor = pow(10.0, Double(places))
    return (self * factor).rounded() / factor
  }
}

#Preview {
  NavigationStack {
    PlayerPreferencesView()
  }
}
