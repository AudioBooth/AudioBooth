import Combine
import SwiftUI

struct BookmarksSheet: View {
  @ObservedObject var model: Model

  var body: some View {
    List {
      Button(action: model.onAddTapped) {
        Label("Add Bookmark", systemImage: "bookmark")
      }

      ForEach(model.bookmarks) { bookmark in
        Button(action: { model.onBookmarkTapped(bookmark) }) {
          VStack(alignment: .leading, spacing: 4) {
            Text(bookmark.title)
              .font(.caption)
              .lineLimit(2)

            Text(verbatim: Duration.seconds(bookmark.time).formatted(.time(pattern: .hourMinuteSecond)))
              .font(.caption2)
              .foregroundStyle(.secondary)
              .monospacedDigit()
          }
        }
        .swipeActions {
          Button(action: { model.onRenameTapped(bookmark) }) {
            Label("Rename", systemImage: "pencil")
          }
        }
      }
    }
    .navigationTitle("Bookmarks")
    .navigationBarTitleDisplayMode(.inline)
    .onAppear(perform: model.onAppear)
    .sheet(item: $model.renamingBookmark) { bookmark in
      NavigationStack {
        TextField(bookmark.title, text: $model.newTitle)
          .onSubmit(model.onRenameSubmitted)
          .navigationTitle("Rename")
          .navigationBarTitleDisplayMode(.inline)
      }
    }
  }
}

extension BookmarksSheet {
  @Observable
  class Model: ObservableObject {
    var isPresented: Bool = false
    var bookmarks: [WatchBookmark]
    var renamingBookmark: WatchBookmark?
    var newTitle: String = ""

    init(bookmarks: [WatchBookmark] = []) {
      self.bookmarks = bookmarks
    }

    func onAppear() {}
    func onAddTapped() {}
    func onBookmarkTapped(_ bookmark: WatchBookmark) {}
    func onRenameTapped(_ bookmark: WatchBookmark) {}
    func onRenameSubmitted() {}
  }
}

#Preview {
  NavigationStack {
    BookmarksSheet(
      model: BookmarksSheet.Model(
        bookmarks: [
          WatchBookmark(time: 754, title: "11/9/2026 21:14"),
          WatchBookmark(time: 3610, title: "A passage to come back to"),
        ]
      )
    )
  }
}
