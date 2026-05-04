import Combine
import SwiftUI

struct TVPlayerView: View {
  @ObservedObject var model: Model
  @FocusState private var playButtonFocused: Bool
  @State private var isShowingChapters = false
  @State private var isShowingSpeed = false
  var autoFocusPlay = false

  var body: some View {
    ZStack {
      Color.black.ignoresSafeArea()

      playerBackground
        .ignoresSafeArea()

      if model.isLoading {
        ProgressView("Loading...")
      } else {
        playerContent
      }
    }
    .background(.black)
    .fullScreenCover(isPresented: $isShowingChapters) {
      chaptersSheet
    }
    .fullScreenCover(isPresented: $isShowingSpeed) {
      speedSheet
    }
    .onAppear {
      model.onAppear()
      if autoFocusPlay {
        playButtonFocused = true
      }
    }
    .onDisappear(perform: model.onDisappear)
    .onPlayPauseCommand { model.onPlayPauseTapped() }
  }

  var playerBackground: some View {
    let color = model.backgroundColor
    let dark = Color(white: 0.08)
    return MeshGradient(
      width: 3,
      height: 3,
      points: [
        [0, 0], [0.5, 0], [1, 0],
        [0, 0.5], [0.5, 0.5], [1, 0.5],
        [0, 1], [0.5, 1], [1, 1],
      ],
      colors: [
        color, color, color.opacity(0.8),
        color, color.opacity(0.7), color.opacity(0.4),
        color.opacity(0.6), color.opacity(0.3), dark,
      ]
    )
  }

  var playerContent: some View {
    VStack(spacing: 0) {
      Spacer()

      metadataSection

      Spacer()
        .frame(height: 60)

      progressSection

      Spacer()
        .frame(height: 40)

      controlsSection

      Spacer()
    }
    .padding(.horizontal, 80)
  }

  var metadataSection: some View {
    HStack(alignment: .center, spacing: 60) {
      TVCover(url: model.coverURL)
        .frame(width: 400, height: 400)

      VStack(alignment: .leading, spacing: 16) {
        Text(model.title)
          .font(.system(size: 56, weight: .bold))
          .lineLimit(3)

        VStack(alignment: .leading, spacing: 4) {
          if let author = model.author {
            Text("by \(author)")
              .font(.callout)
              .foregroundStyle(.secondary)
          }

          if let narrator = model.narrator {
            Text("Narrated by \(narrator)")
              .font(.callout)
              .foregroundStyle(.secondary)
          }
        }

        HStack(spacing: 32) {
          if let chapterTitle = model.currentChapterTitle {
            Button {
              isShowingChapters = true
            } label: {
              infoPill(label: "CHAPTER", value: chapterTitle)
                .hoverEffect(.lift)
            }
            .buttonStyle(.borderless)
          }

          Button {
            isShowingSpeed = true
          } label: {
            infoPill(
              label: "PLAYBACK SPEED",
              value: "\(Double(model.playbackSpeed).formatted(.number.precision(.fractionLength(2))))×"
            )
            .hoverEffect(.lift)
          }
          .buttonStyle(.borderless)
        }
        .padding(.top, 8)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  func infoPill(label: String, value: String) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(label)
        .font(.caption2)
        .fontWeight(.medium)
        .tracking(0.5)
        .foregroundStyle(.secondary)

      Text(value)
        .font(.callout)
        .fontWeight(.semibold)
        .lineLimit(1)
    }
    .padding(.horizontal, 20)
    .padding(.vertical, 12)
    .background(.ultraThinMaterial)
    .clipShape(RoundedRectangle(cornerRadius: 12))
  }

  var progressSection: some View {
    VStack(spacing: 8) {
      ProgressView(value: model.chapterProgress)
        .tint(.orange)

      HStack {
        Text(Duration.seconds(model.chapterCurrentTime), format: .time(pattern: .hourMinuteSecond))
          .font(.caption)
          .monospacedDigit()
          .foregroundStyle(.secondary)

        Spacer()

        Text(
          verbatim:
            "\(Duration.seconds(model.duration - model.currentTime).formatted(.time(pattern: .hourMinute))) remaining"
        )
        .font(.caption)
        .monospacedDigit()
        .foregroundStyle(.secondary)

        Spacer()

        Text(
          verbatim:
            "-\(Duration.seconds(model.chapterDuration - model.chapterCurrentTime).formatted(.time(pattern: .hourMinuteSecond)))"
        )
        .font(.caption)
        .monospacedDigit()
        .foregroundStyle(.orange)
      }
    }
  }

  var controlsSection: some View {
    HStack(spacing: 32) {
      Button(action: model.onPreviousChapter) {
        Image(systemName: "backward.end.fill")
          .font(.title3)
      }
      .disabled(!model.hasPreviousChapter)

      Button(action: model.onSkipBackward) {
        Image(systemName: "gobackward.15")
          .font(.title2)
      }

      Button(action: model.onPlayPauseTapped) {
        Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
          .font(.largeTitle)
      }
      .focused($playButtonFocused)

      Button(action: model.onSkipForward) {
        Image(systemName: "goforward.30")
          .font(.title2)
      }

      Button(action: model.onNextChapter) {
        Image(systemName: "forward.end.fill")
          .font(.title3)
      }
      .disabled(!model.hasNextChapter)
    }
  }

  var speedSheet: some View {
    ZStack {
      Rectangle()
        .fill(.ultraThinMaterial)
        .ignoresSafeArea()

      VStack(spacing: 32) {
        Text("Playback Speed")
          .font(.title2)
          .fontWeight(.semibold)

        Text(verbatim: "\(Double(model.playbackSpeed).formatted(.number.precision(.fractionLength(2))))×")
          .font(.system(size: 96, weight: .bold))
          .monospacedDigit()
          .contentTransition(.numericText())
          .animation(.snappy, value: model.playbackSpeed)

        HStack(spacing: 40) {
          Button(action: model.onSpeedDecrease) {
            Image(systemName: "minus")
              .font(.title)
              .fontWeight(.semibold)
              .frame(width: 80, height: 80)
          }
          .disabled(model.playbackSpeed <= 0.5)

          Button(action: model.onSpeedIncrease) {
            Image(systemName: "plus")
              .font(.title)
              .fontWeight(.semibold)
              .frame(width: 80, height: 80)
          }
          .disabled(model.playbackSpeed >= 3.5)
        }

        if !model.speedPresets.isEmpty {
          HStack(spacing: 16) {
            ForEach(model.speedPresets, id: \.self) { preset in
              presetButton(for: preset)
            }
          }
          .padding(.top, 8)
        }

        Button("Done") {
          isShowingSpeed = false
        }
        .padding(.top, 16)
      }
      .padding(60)
    }
  }

  @ViewBuilder
  private func presetButton(for preset: Float) -> some View {
    let isSelected = abs(model.playbackSpeed - preset) < 0.01
    Button {
      model.onSpeedPresetSelected(preset)
    } label: {
      Text(verbatim: "\(Double(preset).formatted(.number.precision(.fractionLength(0...2))))×")
        .font(.title3)
        .fontWeight(isSelected ? .bold : .regular)
        .foregroundStyle(isSelected ? Color.orange : .primary)
        .frame(minWidth: 100, minHeight: 60)
    }
  }

  var chaptersSheet: some View {
    ZStack {
      Rectangle()
        .fill(.ultraThinMaterial)
        .ignoresSafeArea()

      List {
        Section {
          ForEach(model.chapterItems) { chapter in
            let isCurrent = chapter.title == model.currentChapterTitle
            Button {
              model.onChapterSelected(chapter)
              isShowingChapters = false
            } label: {
              HStack {
                Text(chapter.title)
                  .foregroundStyle(isCurrent ? .orange : .primary)
                Spacer()
                Text(Duration.seconds(chapter.end - chapter.start), format: .time(pattern: .hourMinuteSecond))
                  .foregroundStyle(.secondary)
                if isCurrent {
                  Image(systemName: "waveform")
                    .foregroundStyle(.orange)
                }
              }
            }
          }
        }
      }
    }
  }
}

extension TVPlayerView {
  struct ChapterItem: Identifiable {
    let id: Int
    let title: String
    let start: Double
    let end: Double
  }

  @Observable
  class Model: ObservableObject, Identifiable {
    let id: String
    var title: String
    var author: String?
    var narrator: String?
    var coverURL: URL?
    var isPlaying: Bool
    var isLoading: Bool
    var progress: Double
    var chapterProgress: Double
    var currentTime: TimeInterval
    var duration: TimeInterval
    var chapterCurrentTime: TimeInterval
    var chapterDuration: TimeInterval
    var playbackSpeed: Float
    var speedPresets: [Float]
    var currentChapterTitle: String?
    var hasPreviousChapter: Bool
    var hasNextChapter: Bool
    var backgroundColor: Color
    var chapterItems: [ChapterItem]

    func onAppear() {}
    func onDisappear() {}
    func onPlayPauseTapped() {}
    func onSkipForward() {}
    func onSkipBackward() {}
    func onPreviousChapter() {}
    func onNextChapter() {}
    func onSpeedIncrease() {}
    func onSpeedDecrease() {}
    func onSpeedPresetSelected(_ speed: Float) {}
    func onChapterSelected(_ chapter: ChapterItem) {}
    func onStop() {}

    init(
      id: String = "",
      title: String = "",
      author: String? = nil,
      narrator: String? = nil,
      coverURL: URL? = nil,
      isPlaying: Bool = false,
      isLoading: Bool = true,
      progress: Double = 0,
      chapterProgress: Double = 0,
      currentTime: TimeInterval = 0,
      duration: TimeInterval = 0,
      chapterCurrentTime: TimeInterval = 0,
      chapterDuration: TimeInterval = 0,
      playbackSpeed: Float = 1.0,
      speedPresets: [Float] = [],
      currentChapterTitle: String? = nil,
      hasPreviousChapter: Bool = false,
      hasNextChapter: Bool = false,
      backgroundColor: Color = .black,
      chapterItems: [ChapterItem] = []
    ) {
      self.id = id
      self.title = title
      self.author = author
      self.narrator = narrator
      self.coverURL = coverURL
      self.isPlaying = isPlaying
      self.isLoading = isLoading
      self.progress = progress
      self.chapterProgress = chapterProgress
      self.currentTime = currentTime
      self.duration = duration
      self.chapterCurrentTime = chapterCurrentTime
      self.chapterDuration = chapterDuration
      self.playbackSpeed = playbackSpeed
      self.speedPresets = speedPresets
      self.currentChapterTitle = currentChapterTitle
      self.hasPreviousChapter = hasPreviousChapter
      self.hasNextChapter = hasNextChapter
      self.backgroundColor = backgroundColor
      self.chapterItems = chapterItems
    }

  }
}
