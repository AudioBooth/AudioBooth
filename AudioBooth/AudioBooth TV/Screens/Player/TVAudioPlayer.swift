import AVFoundation
import Combine
import Models

final class TVAudioPlayer {
  enum PlaybackState {
    case playing
    case paused
    case stopped
    case buffering
    case ready
    case error
  }

  enum Event {
    case timeUpdate(TimeInterval)
    case stateChanged(PlaybackState)
    case seek(TimeInterval)
    case rateChanged(Float)
    case finished
    case stalled
    case error(Error?)
  }

  private let player = AVPlayer()
  private let mediaProgress: MediaProgress
  private let headers: [String: String]?
  private var tracks: [Track] = []
  private var urlResolver: (Track) -> URL? = { _ in nil }
  private(set) var currentTrackIndex: Int = 0
  private var isPrepared: Bool = false
  private var timeObserver: Any?
  private var cancellables = Set<AnyCancellable>()
  private var itemObservers = Set<AnyCancellable>()

  let events = PassthroughSubject<Event, Never>()

  var time: TimeInterval {
    if isPrepared { return mediaProgress.currentTime }
    guard !tracks.isEmpty else { return player.currentSeconds }
    return tracks[currentTrackIndex].startOffset + player.currentSeconds
  }

  var totalDuration: TimeInterval {
    mediaProgress.duration
  }

  var isPlaying: Bool {
    player.timeControlStatus == .playing
  }

  var isBuffering: Bool {
    player.timeControlStatus == .waitingToPlayAtSpecifiedRate
  }

  var hasContent: Bool {
    !tracks.isEmpty
  }

  var rate: Float {
    get { player.defaultRate }
    set {
      player.defaultRate = newValue
      if player.timeControlStatus == .playing {
        player.rate = newValue
      }
      events.send(.rateChanged(newValue))
    }
  }

  init(mediaProgress: MediaProgress, headers: [String: String]? = nil) {
    self.mediaProgress = mediaProgress
    self.headers = headers
    player.allowsExternalPlayback = false
    setupObservers()
  }

  deinit {
    removeTimeObserver()
  }

  func prepare(tracks: [Track], urlResolver: @escaping (Track) -> URL?) {
    self.tracks = tracks.filter { urlResolver($0) != nil }
    self.urlResolver = urlResolver
    isPrepared = !self.tracks.isEmpty
    addTimeObserver()
  }

  func pause() {
    player.pause()
  }

  func resume() {
    if !isPrepared, let item = player.currentItem, item.status != .failed {
      player.play()
      return
    }
    if isPrepared, tracks.isEmpty {
      isPrepared = false
      events.send(.error(nil))
      return
    }
    reload()
  }

  func reload() {
    isPrepared = false
    let (trackIndex, offset) = trackAndOffset(for: mediaProgress.currentTime)
    currentTrackIndex = trackIndex
    loadTrack(at: trackIndex, seekTo: offset, autoPlay: true)
  }

  func stop() {
    removeTimeObserver()
    player.pause()
    player.replaceCurrentItem(with: nil)
    events.send(.stateChanged(.stopped))
  }

  func seek(to time: TimeInterval) {
    if isPrepared {
      events.send(.timeUpdate(time))
      events.send(.seek(time))
      return
    }

    guard !tracks.isEmpty else {
      player.seek(to: CMTime(seconds: time, preferredTimescale: 1000)) { [weak self] _ in
        self?.events.send(.seek(time))
      }
      return
    }

    let (targetIndex, offset) = trackAndOffset(for: time)

    if targetIndex == currentTrackIndex {
      player.seek(to: CMTime(seconds: offset, preferredTimescale: 1000)) { [weak self] _ in
        self?.events.send(.seek(time))
      }
      return
    }

    currentTrackIndex = targetIndex
    guard targetIndex < tracks.count else { return }
    loadTrack(at: targetIndex, seekTo: offset, autoPlay: isPlaying)
    events.send(.seek(time))
  }
}

private extension TVAudioPlayer {
  func loadTrack(at index: Int, seekTo offset: TimeInterval, autoPlay: Bool) {
    guard index < tracks.count else { return }
    guard let url = urlResolver(tracks[index]) else {
      events.send(.error(nil))
      return
    }

    let item = AVPlayerItem(url: url, headers: headers)
    observeItem(item)
    player.replaceCurrentItem(with: item)

    if offset > 0 {
      player.seek(to: CMTime(seconds: offset, preferredTimescale: 1000)) { [weak self] _ in
        guard let self, autoPlay else { return }
        player.play()
        player.rate = player.defaultRate
      }
    } else if autoPlay {
      player.play()
      player.rate = player.defaultRate
    }
  }

  func advanceToNextTrack() {
    guard currentTrackIndex < tracks.count - 1 else {
      events.send(.finished)
      return
    }
    currentTrackIndex += 1
    loadTrack(at: currentTrackIndex, seekTo: 0, autoPlay: true)
  }

  func trackAndOffset(for time: TimeInterval) -> (Int, TimeInterval) {
    guard !tracks.isEmpty else { return (0, time) }

    let totalDuration = tracks.reduce(0) { $0 + $1.duration }
    let clampedTime = max(0, min(time, totalDuration))

    for (i, track) in tracks.enumerated() {
      let trackEnd = track.startOffset + track.duration
      if clampedTime < trackEnd || i == tracks.count - 1 {
        return (i, clampedTime - track.startOffset)
      }
    }
    return (0, 0)
  }

  func setupObservers() {
    player.publisher(for: \.timeControlStatus)
      .removeDuplicates()
      .sink { [weak self] status in
        guard let self else { return }
        switch status {
        case .paused:
          events.send(.stateChanged(.paused))
        case .playing:
          events.send(.stateChanged(.playing))
        case .waitingToPlayAtSpecifiedRate where player.status != .readyToPlay:
          events.send(.stateChanged(.buffering))
        default:
          break
        }
      }
      .store(in: &cancellables)
  }

  func observeItem(_ item: AVPlayerItem) {
    itemObservers.removeAll()

    item.publisher(for: \.status)
      .removeDuplicates()
      .sink { [weak self] status in
        switch status {
        case .readyToPlay:
          self?.events.send(.stateChanged(.ready))
        case .failed:
          self?.events.send(.error(item.error))
        default:
          break
        }
      }
      .store(in: &itemObservers)

    NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime, object: item)
      .sink { [weak self] _ in
        self?.advanceToNextTrack()
      }
      .store(in: &itemObservers)

    NotificationCenter.default.publisher(for: AVPlayerItem.playbackStalledNotification, object: item)
      .sink { [weak self] _ in
        self?.events.send(.stalled)
      }
      .store(in: &itemObservers)
  }

  func addTimeObserver() {
    removeTimeObserver()
    let interval = CMTime(seconds: 0.5, preferredTimescale: 1000)
    timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] _ in
      guard let self, !isPrepared, player.currentSeconds > 0 else { return }
      events.send(.timeUpdate(time))
    }
  }

  func removeTimeObserver() {
    if let observer = timeObserver {
      player.removeTimeObserver(observer)
      timeObserver = nil
    }
  }
}

private extension AVPlayer {
  var currentSeconds: TimeInterval {
    let seconds = currentTime().seconds
    return seconds.isNaN ? 0 : seconds
  }
}

private extension AVPlayerItem {
  convenience init(url: URL, headers: [String: String]?) {
    if !url.isFileURL, let headers, !headers.isEmpty {
      let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
      self.init(asset: asset)
    } else {
      self.init(asset: AVURLAsset(url: url))
    }
  }
}
