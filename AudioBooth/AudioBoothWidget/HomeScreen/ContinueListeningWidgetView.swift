import Models
import SwiftUI
import WidgetKit

struct ContinueListeningWidgetView: View {
  let entry: AudioBoothWidgetEntry

  private let columns = 3

  var body: some View {
    Group {
      if entry.recentBooks.isEmpty {
        WidgetEmptyStateView()
      } else {
        HStack(alignment: .top, spacing: 12) {
          ForEach(entry.recentBooks, id: \.bookID) { book in
            BookColumn(entry: entry, book: book)
          }

          ForEach(entry.recentBooks.count..<max(columns, entry.recentBooks.count), id: \.self) { _ in
            Color.clear
          }
        }
      }
    }
    .homeScreenWidgetBackground()
  }
}

private struct BookColumn: View {
  let entry: AudioBoothWidgetEntry
  let book: BookListEntry

  @Environment(\.widgetRenderingMode) private var renderingMode

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Color.gray.opacity(0.3)
        .overlay { cover }
        .clipShape(.rect(cornerRadius: 8))
        .overlay {
          Link(destination: url) { Color.clear }
            .accessibilityHidden(true)
        }
        .aspectRatio(1, contentMode: .fit)
        .overlay(alignment: .bottomTrailing) {
          BookPlaybackButton(entry: entry, book: book)
            .font(.system(size: 28))
            .symbolRenderingMode(renderingMode == .fullColor ? .palette : .monochrome)
            .foregroundStyle(.black, .white)
            .padding([.bottom, .trailing], 3)
        }

      Link(destination: url) {
        VStack(alignment: .leading, spacing: 0) {
          Text(verbatim: book.title)
            .fontWeight(.semibold)
            .foregroundStyle(.white)

          Text(verbatim: book.author)
            .foregroundStyle(.white.opacity(0.8))
        }
        .font(.caption2)
        .lineLimit(1)
      }
    }
    .buttonStyle(.plain)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }

  private var url: URL {
    URL(string: "audiobooth://open/\(book.bookID)")!
  }

  @ViewBuilder
  private var cover: some View {
    if let coverImage = entry.recentBookImages[book.bookID] {
      Image(uiImage: coverImage)
        .resizable()
        .widgetAccentedRenderingMode(.desaturated)
        .aspectRatio(contentMode: .fill)
    } else {
      Image(systemName: "book.fill")
        .font(.system(size: 28))
        .foregroundStyle(.white.opacity(0.5))
    }
  }
}
