import API
import Combine
import Models
import SwiftUI

struct PlaybackSessionListView: View {
  @Environment(\.appTheme) var theme
  @ObservedObject var model: Model

  @ScaledMetric(relativeTo: .title) private var coverSize: CGFloat = 80

  var body: some View {
    List {
      ForEach(model.sessions, id: \.id) { session in
        VStack(alignment: .leading, spacing: 0) {
          HStack(alignment: .top, spacing: 12) {
            AsyncImage(url: coverURL(for: session.libraryItemID)) { image in
              image
                .resizable()
                .aspectRatio(contentMode: .fill)
            } placeholder: {
              Rectangle()
                .fill(Color.gray.opacity(0.3))
            }
            .frame(width: coverSize, height: coverSize)
            .clipShape(.rect(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 8) {
              VStack(alignment: .leading, spacing: 0) {
                Text(session.displayTitle ?? session.libraryItemID)
                  .foregroundColor(.primary)
                  .fontWeight(.medium)
                  .font(.callout)

                if let displayAuthor = session.displayAuthor {
                  Text(displayAuthor)
                    .foregroundColor(.secondary)
                    .font(.footnote)
                }
              }
              .lineLimit(1)

              VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                  HStack(spacing: 4) {
                    Image(systemName: "clock")
                    Text(
                      formatDuration(session.timeListening + session.pendingListeningTime)
                    )
                  }
                  .fontWeight(.medium)
                  .foregroundColor(.accentColor)

                  Text(verbatim: "•")

                  Text(verbatim: "\(formatTime(session.startTime)) → \(formatTime(session.currentTime))")
                }

                HStack(spacing: 6) {
                  Text(formatDate(session.updatedAt))

                  Text(verbatim: "•")

                  Text(session.updatedAt.formatted(date: .omitted, time: .shortened))
                }
              }
              .foregroundColor(.secondary)
              .font(.caption)
            }
          }
          .padding(.bottom, 8)

          VStack(alignment: .leading, spacing: 4) {
            HStack {
              HStack(spacing: 6) {
                Text("\(session.progress.formatted(.percent.precision(.fractionLength(0)))) complete")

                Text(verbatim: "•")

                Text((session.duration - session.currentTime).formattedTimeRemaining)
              }
              .foregroundColor(.secondary)

              Spacer()

              HStack(spacing: 4) {
                if session.pendingListeningTime > 0 {
                  Image(systemName: "icloud.and.arrow.up")
                    .foregroundColor(.orange)
                }
                if session.isRemote {
                  Image(systemName: "network")
                    .foregroundColor(.blue)
                } else {
                  Image(systemName: "internaldrive")
                    .foregroundColor(.green)
                }
              }
            }
            .font(.caption)

            ProgressView(value: session.progress)
              .tint(.green)
          }

          Text(session.id)
            .font(.caption2)
            .foregroundColor(.secondary)
            .padding(.top, 10)
        }
        .listRowBackground(theme.colors.background.card)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
          if session.id != model.currentSessionID {
            Button(role: .destructive) {
              model.onDelete(session)
            } label: {
              Label("Delete", systemImage: "trash")
            }
          }
        }
      }
    }
    .scrollContentBackground(.hidden)
    .background(theme.colors.background.page.ignoresSafeArea())
    .navigationTitle("Playback Sessions")
    .navigationBarTitleDisplayMode(.inline)
    .onAppear(perform: model.onAppear)
  }

  private func coverURL(for libraryItemID: String) -> URL? {
    guard let serverURL = Audiobookshelf.shared.serverURL else { return nil }
    var url = serverURL.appendingPathComponent("api/items/\(libraryItemID)/cover")
    url.append(queryItems: [URLQueryItem(name: "raw", value: "1")])
    return url
  }

  private func formatDuration(_ duration: TimeInterval) -> String {
    Duration.seconds(duration).formatted(
      .units(
        allowed: [.hours, .minutes, .seconds],
        width: .abbreviated,
        maximumUnitCount: 2
      )
    )
  }

  private func formatTime(_ duration: TimeInterval) -> String {
    Duration.seconds(duration).formatted(.time(pattern: .hourMinuteSecond))
  }

  private func formatDate(_ date: Date) -> String {
    let calendar = Calendar.current
    if calendar.isDateInToday(date) {
      return String(localized: "Today")
    } else if calendar.isDateInYesterday(date) {
      return String(localized: "Yesterday")
    } else {
      return date.formatted(.dateTime.month().day())
    }
  }
}

extension PlaybackSessionListView {
  @MainActor
  @Observable
  class Model: ObservableObject {
    var sessions: [PlaybackSession]
    var currentSessionID: String?

    func onAppear() {}
    func onDelete(_ session: PlaybackSession) {}

    init(sessions: [PlaybackSession] = []) {
      self.sessions = sessions
    }
  }
}

extension PlaybackSessionListView.Model {
  static var mock = PlaybackSessionListView.Model(
    sessions: [
      PlaybackSession(
        libraryItemID: "book-1",
        startTime: 1700,
        currentTime: 1800,
        timeListening: 3020,
        pendingListeningTime: 600,
        duration: 7200,
        displayTitle: "The Great Gatsby",
        displayAuthor: "F. Scott Fitzgerald"
      ),
      PlaybackSession(
        libraryItemID: "book-2",
        startTime: 550,
        currentTime: 600,
        timeListening: 1200,
        pendingListeningTime: 0,
        duration: 3600
      ),
    ]
  )
}

#Preview {
  NavigationStack {
    PlaybackSessionListView(model: .mock)
  }
}
