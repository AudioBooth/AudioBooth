import Combine
import SwiftUI

final class PlayerQueueViewModel: PlayerQueueView.Model {
  private let playerManager = PlayerManager.shared
  private var cancellables = Set<AnyCancellable>()

  init() {
    super.init()

    playerManager.$current
      .sink { [weak self] current in
        self?.currentItem = current.map { current in
          QueueItem(
            bookID: current.id,
            title: current.title,
            details: current.playbackProgress.totalTimeRemaining.formattedTimeRemaining,
            coverURL: current.coverURL,
            podcastID: current.podcastID
          )
        }
      }
      .store(in: &cancellables)

    playerManager.$queue
      .sink { [weak self] queue in
        self?.queue = queue
      }
      .store(in: &cancellables)
  }

  override func onDelete(at offsets: IndexSet) {
    queue.remove(atOffsets: offsets)
    playerManager.reorderQueue(queue)
  }

  override func onMove(from source: IndexSet, to destination: Int) {
    queue.move(fromOffsets: source, toOffset: destination)
    playerManager.reorderQueue(queue)
  }

  override func onPlayTapped(_ item: QueueItem) {
    playerManager.playFromQueue(item)
  }

  override func onClearQueueTapped() {
    playerManager.clearQueue()
  }

  override func onClearCurrentTapped() {
    playerManager.clearCurrent()

    if UserPreferences.shared.autoPlayNextInQueue, let nextItem = queue.first {
      playerManager.playFromQueue(nextItem)
    } else {
      playerManager.loadNextInQueue()
    }
  }
}
