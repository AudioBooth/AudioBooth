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
    title: String,
    author: String?,
    coverURL: URL?,
    currentTime: TimeInterval,
    duration: TimeInterval
  ) {
    setupAudioSession()

    info[MPNowPlayingInfoPropertyMediaType] = MPNowPlayingInfoMediaType.audio.rawValue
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
    let commandCenter = MPRemoteCommandCenter.shared()
    commandCenter.playCommand.removeTarget(self)
    commandCenter.pauseCommand.removeTarget(self)
    commandCenter.togglePlayPauseCommand.removeTarget(self)
    commandCenter.skipForwardCommand.removeTarget(self)
    commandCenter.skipBackwardCommand.removeTarget(self)
    commandCenter.changePlaybackPositionCommand.removeTarget(self)
    MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
  }

  private func setupAudioSession() {
    do {
      let audioSession = AVAudioSession.sharedInstance()
      try audioSession.setCategory(.playback, mode: .spokenAudio)
      try audioSession.setActive(true)
    } catch {
      AppLogger.player.error("Failed to configure audio session: \(error)")
    }
  }

  private func setupRemoteCommands() {
    let commandCenter = MPRemoteCommandCenter.shared()

    commandCenter.playCommand.addTarget { [weak self] _ in
      self?.onPlay?()
      return .success
    }

    commandCenter.pauseCommand.addTarget { [weak self] _ in
      self?.onPause?()
      return .success
    }

    commandCenter.togglePlayPauseCommand.addTarget { [weak self] _ in
      if self?.player?.isPlaying == true {
        self?.onPause?()
      } else {
        self?.onPlay?()
      }
      return .success
    }

    commandCenter.skipForwardCommand.preferredIntervals = [30]
    commandCenter.skipForwardCommand.addTarget { [weak self] _ in
      self?.onSkipForward?()
      return .success
    }

    commandCenter.skipBackwardCommand.preferredIntervals = [15]
    commandCenter.skipBackwardCommand.addTarget { [weak self] _ in
      self?.onSkipBackward?()
      return .success
    }

    commandCenter.changePlaybackPositionCommand.addTarget { [weak self] event in
      guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
      self?.onSeek?(event.positionTime)
      return .success
    }
  }

  private func loadArtwork(from url: URL) {
    Task {
      guard let image = try? await ImagePipeline.shared.image(for: url) else { return }
      artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
      update()
    }
  }
}
