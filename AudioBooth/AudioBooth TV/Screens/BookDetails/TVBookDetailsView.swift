import API
import Combine
import SwiftUI
import UIKit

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
              Label(narrator, systemImage: "mic")
                .foregroundStyle(.secondary)
            }

            if let seriesName = model.seriesName {
              Label(seriesName, systemImage: "books.vertical")
                .foregroundStyle(.secondary)
            }

            if model.duration > 0 {
              Label(model.formattedDuration, systemImage: "clock")
                .foregroundStyle(.secondary)
            }

            HStack(spacing: 20) {
              Button(action: model.onPlayTapped) {
                Label(model.progress > 0 ? "Continue" : "Play", systemImage: "play.fill")
              }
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
      let duration = end - start
      let hours = Int(duration) / 3600
      let minutes = Int(duration) % 3600 / 60
      let seconds = Int(duration) % 60
      if hours > 0 {
        return String(format: "%d:%02d:%02d", hours, minutes, seconds)
      } else {
        return String(format: "%d:%02d", minutes, seconds)
      }
    }
  }

  @Observable
  class Model: ObservableObject, Identifiable {
    var title: String
    var author: String?
    var narrator: String?
    var seriesName: String?
    var coverURL: URL?
    var bookDescription: String?
    var duration: Double
    var progress: Double
    var currentTime: Double
    var chapters: [ChapterItem]
    var isLoading: Bool
    var scrollToCurrentChapter: Bool

    var formattedDuration: String {
      let hours = Int(duration) / 3600
      let minutes = (Int(duration) % 3600) / 60
      if hours > 0 {
        return "\(hours)h \(minutes)m"
      }
      return "\(minutes)m"
    }

    var attributedDescription: AttributedString? {
      guard let bookDescription, !bookDescription.isEmpty else { return nil }
      guard let data = bookDescription.data(using: .utf8) else {
        return AttributedString(bookDescription)
      }
      if let nsAttributed = try? NSAttributedString(
        data: data,
        options: [
          .documentType: NSAttributedString.DocumentType.html,
          .characterEncoding: String.Encoding.utf8.rawValue,
        ],
        documentAttributes: nil
      ) {
        let mutable = NSMutableAttributedString(attributedString: nsAttributed)
        while mutable.length > 0,
          let last = mutable.string.unicodeScalars.last,
          CharacterSet.whitespacesAndNewlines.contains(last)
        {
          mutable.deleteCharacters(in: NSRange(location: mutable.length - 1, length: 1))
        }
        let fullRange = NSRange(location: 0, length: mutable.length)
        let baseFont = UIFont.preferredFont(forTextStyle: .body)
        mutable.enumerateAttribute(.font, in: fullRange) { value, range, _ in
          let traits = (value as? UIFont)?.fontDescriptor.symbolicTraits ?? []
          let descriptor = baseFont.fontDescriptor.withSymbolicTraits(traits) ?? baseFont.fontDescriptor
          mutable.addAttribute(.font, value: UIFont(descriptor: descriptor, size: baseFont.pointSize), range: range)
        }
        mutable.removeAttribute(.foregroundColor, range: fullRange)
        mutable.removeAttribute(.backgroundColor, range: fullRange)
        return AttributedString(mutable)
      }
      return AttributedString(bookDescription)
    }

    func onAppear() {}
    func onPlayTapped() {}
    func onChapterTapped(_ chapter: ChapterItem) {}

    init(
      title: String = "",
      author: String? = nil,
      narrator: String? = nil,
      seriesName: String? = nil,
      coverURL: URL? = nil,
      bookDescription: String? = nil,
      duration: Double = 0,
      progress: Double = 0,
      currentTime: Double = 0,
      chapters: [ChapterItem] = [],
      isLoading: Bool = true,
      scrollToCurrentChapter: Bool = false
    ) {
      self.title = title
      self.author = author
      self.narrator = narrator
      self.seriesName = seriesName
      self.coverURL = coverURL
      self.bookDescription = bookDescription
      self.duration = duration
      self.progress = progress
      self.currentTime = currentTime
      self.chapters = chapters
      self.isLoading = isLoading
      self.scrollToCurrentChapter = scrollToCurrentChapter
    }
  }
}
