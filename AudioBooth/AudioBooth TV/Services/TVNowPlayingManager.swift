import AVFoundation
import Combine
import Foundation
import Logging
import MediaPlayer
import Nuke

final class TVNowPlayingManager {
  private var info: [String: Any] = [:]
  private var artwork: MPMediaItemArtwork?
  private var cancellables = Set<AnyCancellable>()

  private weak var player: TVAudioPlayer?
  private var onPlay: (() -> Void)?
  private var onPause: (() -> Void)?
  private var onSkipForward: (() -> Void)?
  private var onSkipBackward: (() -> Void)?
  private var onSeek: ((TimeInterval) -> Void)?

  init(
    id: String,
    title: String,
    author: String?,
    coverURL: URL?,
    currentTime: TimeInterval,
    duration: TimeInterval
  ) {
    setupAudioSession()

    info[MPNowPlayingInfoPropertyMediaType] = MPNowPlayingInfoMediaType.audio.rawValue
    info[MPNowPlayingInfoPropertyExternalContentIdentifier] = id
    info[MPMediaItemPropertyTitle] = title
    info[MPMediaItemPropertyArtist] = author
    info[MPMediaItemPropertyPlaybackDuration] = duration
    info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = currentTime
    info[MPNowPlayingInfoPropertyDefaultPlaybackRate] = 1.0
    info[MPNowPlayingInfoPropertyPlaybackRate] = 0.0

    MPNowPlayingInfoCenter.default().nowPlayingInfo = info

    if let coverURL {
      loadArtwork(from: coverURL)
    }
  }

  func configure(
    player: TVAudioPlayer,
    onPlay: @escaping () -> Void,
    onPause: @escaping () -> Void,
    onSkipForward: @escaping () -> Void,
    onSkipBackward: @escaping () -> Void,
    onSeek: @escaping (TimeInterval) -> Void
  ) {
    self.player = player
    self.onPlay = onPlay
    self.onPause = onPause
    self.onSkipForward = onSkipForward
    self.onSkipBackward = onSkipBackward
    self.onSeek = onSeek

    setupRemoteCommands()

    player.events
      .sink { [weak self] event in
        switch event {
        case .stateChanged, .seek, .rateChanged:
          self?.update()
        default:
          break
        }
      }
      .store(in: &cancellables)

    update()
  }

  func update() {
    guard let player else { return }

    info[MPMediaItemPropertyArtwork] = artwork
    info[MPNowPlayingInfoPropertyDefaultPlaybackRate] = player.rate
    info[MPNowPlayingInfoPropertyPlaybackRate] = player.isPlaying ? player.rate : 0.0
    info[MPMediaItemPropertyPlaybackDuration] = player.totalDuration
    info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = player.time

    MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    MPNowPlayingInfoCenter.default().playbackState = player.isPlaying ? .playing : .paused
  }

  func clear() {
    cancellables.removeAll()
    let center = MPRemoteCommandCenter.shared()
    for command in [
      center.playCommand, center.pauseCommand, center.togglePlayPauseCommand,
      center.skipForwardCommand, center.skipBackwardCommand, center.changePlaybackPositionCommand,
      center.nextTrackCommand, center.previousTrackCommand,
    ] {
      command.removeTarget(nil)
    }
    MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
  }

  private func setupAudioSession() {
    let audioSession = AVAudioSession.sharedInstance()
    try? audioSession.setCategory(.playback, mode: .spokenAudio)
    try? audioSession.setActive(true)
  }

  private func setupRemoteCommands() {
    let center = MPRemoteCommandCenter.shared()

    center.playCommand.addTarget { [weak self] _ in
      self?.onPlay?(); return .success
    }
    center.pauseCommand.addTarget { [weak self] _ in
      self?.onPause?(); return .success
    }
    center.togglePlayPauseCommand.addTarget { [weak self] _ in
      (self?.player?.isPlaying == true ? self?.onPause : self?.onPlay)?()
      return .success
    }

    center.skipForwardCommand.preferredIntervals = [30]
    center.skipForwardCommand.addTarget { [weak self] _ in
      self?.onSkipForward?(); return .success
    }

    center.skipBackwardCommand.preferredIntervals = [15]
    center.skipBackwardCommand.addTarget { [weak self] _ in
      self?.onSkipBackward?(); return .success
    }

    center.nextTrackCommand.addTarget { [weak self] _ in
      self?.onSkipForward?(); return .success
    }

    center.previousTrackCommand.addTarget { [weak self] _ in
      self?.onSkipBackward?(); return .success
    }

    center.changePlaybackPositionCommand.addTarget { [weak self] event in
      guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
      self?.onSeek?(event.positionTime)
      return .success
    }
  }

  private func loadArtwork(from url: URL) {
    Task {
      let request = ImageRequest(url: url, processors: [.resize(width: 1024)])
      guard let image = try? await ImagePipeline.shared.image(for: request) else { return }
      artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
      update()
    }
  }
}
