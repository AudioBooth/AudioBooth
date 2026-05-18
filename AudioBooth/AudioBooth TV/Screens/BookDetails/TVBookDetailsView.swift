import API
import Combine
import SwiftUI

struct TVBookDetailsView: View {
  @ObservedObject var model: Model
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    Group {
      if model.isLoading {
        ProgressView()
      } else {
        content
      }
    }
    .onAppear(perform: model.onAppear)
    .onExitCommand { dismiss() }
  }

  var content: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 40) {
        HStack(alignment: .top, spacing: 60) {
          TVCover(url: model.coverURL, progress: model.progress)
            .frame(width: 400)

          VStack(alignment: .leading, spacing: 20) {
            Text(model.title)
              .font(.title)

            if let author = model.author {
              Text(author)
                .font(.title3)
                .foregroundStyle(.secondary)
            }

            if let narrator = model.narrator {
              Label(narrator, systemImage: "mic").foregroundStyle(.secondary)
            }
            if let seriesName = model.seriesName {
              Label(seriesName, systemImage: "books.vertical").foregroundStyle(.secondary)
            }
            if model.duration > 0 {
              Label(model.formattedDuration, systemImage: "clock").foregroundStyle(.secondary)
            }

            Button(action: model.onPlayTapped) {
              Label(model.progress > 0 ? "Continue" : "Play", systemImage: "play.fill")
            }
            .padding(.top, 10)

            if let description = model.attributedDescription {
              Text(description)
                .font(.body)
                .foregroundStyle(.secondary)
                .lineLimit(10)
                .padding(.top, 10)
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 60)
        .focusSection()

        if !model.chapters.isEmpty {
          chaptersList
        }
      }
      .padding(.vertical, 60)
    }
    .scrollClipDisabled()
  }

  var chaptersList: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("Chapters")
        .font(.title3)
        .fontWeight(.semibold)
        .padding(.horizontal, 60)
        .padding(.bottom, 16)

      List(model.chapters) { chapter in
        let isCurrent = model.currentTime >= chapter.start && model.currentTime < chapter.end
        let isCompleted = model.currentTime >= chapter.end

        Button {
          model.onChapterTapped(chapter)
        } label: {
          HStack(spacing: 12) {
            Image(systemName: "speaker.wave.2.fill")
              .foregroundStyle(Color.accentColor)
              .opacity(isCurrent ? 1 : 0)

            Text(chapter.title)
              .lineLimit(1)
              .foregroundStyle(isCompleted ? .secondary : .primary)

            Spacer()

            Text(chapter.formattedDuration)
              .foregroundStyle(.secondary)
          }
        }

      }
      .listStyle(.grouped)
      .frame(height: CGFloat(model.chapters.count) * 80)
    }
    .focusSection()
  }
}

extension TVBookDetailsView {
  struct ChapterItem: Identifiable, Equatable {
    let id: Int
    let title: String
    let start: Double
    let end: Double

    var formattedDuration: String {
      Duration.seconds(end - start).formatted(.time(pattern: .hourMinuteSecond))
    }
  }

  @Observable
  class Model: ObservableObject {
    var title = ""
    var author: String?
    var narrator: String?
    var seriesName: String?
    var coverURL: URL?
    var attributedDescription: AttributedString?
    var duration: Double = 0
    var progress: Double = 0
    var currentTime: Double = 0
    var chapters: [ChapterItem] = []
    var isLoading = true
    var scrollToCurrentChapter = false

    var formattedDuration: String {
      Duration.seconds(duration).formatted(.units(allowed: [.hours, .minutes], width: .narrow))
    }

    func onAppear() {}
    func onPlayTapped() {}
    func onChapterTapped(_ chapter: ChapterItem) {}
  }
}
