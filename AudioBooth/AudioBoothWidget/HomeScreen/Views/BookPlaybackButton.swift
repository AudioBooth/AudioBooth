import AppIntents
import Models
import PlayerIntents
import SwiftUI

struct BookPlaybackButton: View {
  let entry: AudioBoothWidgetEntry
  let book: BookListEntry

  var body: some View {
    Group {
      if let playbackState = entry.playbackState,
        playbackState.bookID == book.bookID,
        playbackState.isPlaying
      {
        Button(intent: PausePlaybackIntent()) {
          Image(systemName: "pause.circle.fill")
        }
      } else {
        Button(intent: PlayBookIntent(bookID: book.bookID)) {
          Image(systemName: "play.circle.fill")
        }
      }
    }
    .buttonStyle(.plain)
  }
}
