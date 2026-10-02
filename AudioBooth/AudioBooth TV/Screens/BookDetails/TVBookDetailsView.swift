import API
import Combine
import SwiftUI

struct TVBookDetailsView: View {
  @ObservedObject var model: Model
  @Environment(\.dismiss) private var dismiss
  @State private var isShowingDescription = false
  @State private var descriptionHeight: CGFloat = 0
  @State private var fullDescriptionHeight: CGFloat = 0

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
    .fullScreenCover(isPresented: $isShowingDescription) {
      descriptionSheet
    }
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

            if !model.descriptionParagraphs.isEmpty {
              descriptionSection
                .padding(.top, 30)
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

  private var isDescriptionTruncated: Bool {
    fullDescriptionHeight > descriptionHeight + 1
  }

  @ViewBuilder
  var descriptionSection: some View {
    if isDescriptionTruncated {
      Button {
        isShowingDescription = true
      } label: {
        descriptionText
          .mask { descriptionMoreMask }
          .overlay(alignment: Alignment(horizontal: .trailing, vertical: .lastTextBaseline)) {
            Text("MORE")
              .font(.caption)
              .fontWeight(.bold)
          }
      }
      .buttonStyle(DescriptionButtonStyle())
    } else {
      descriptionText
    }
  }

  var descriptionText: some View {
    Text(model.descriptionPreview)
      .font(.body)
      .lineLimit(10)
      .frame(maxWidth: .infinity, alignment: .leading)
      .onGeometryChange(for: CGFloat.self, of: \.size.height) { descriptionHeight = $0 }
      .background(alignment: .top) {
        Text(model.descriptionPreview)
          .font(.body)
          .fixedSize(horizontal: false, vertical: true)
          .hidden()
          .onGeometryChange(for: CGFloat.self, of: \.size.height) { fullDescriptionHeight = $0 }
      }
  }

  var descriptionMoreMask: some View {
    Rectangle()
      .overlay(alignment: .bottomTrailing) {
        HStack(spacing: 0) {
          LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
            .frame(width: 80)
          Rectangle()
            .frame(width: 110)
        }
        .frame(height: UIFont.preferredFont(forTextStyle: .body).lineHeight)
        .blendMode(.destinationOut)
      }
      .compositingGroup()
  }

  var descriptionSheet: some View {
    ZStack {
      Rectangle()
        .fill(.ultraThinMaterial)
        .ignoresSafeArea()

      ScrollView {
        VStack(alignment: .leading, spacing: 24) {
          Text(model.title)
            .font(.title2)
            .fontWeight(.semibold)

          ForEach(model.descriptionParagraphs.indices, id: \.self) { index in
            Text(model.descriptionParagraphs[index])
              .font(.body)
              .focusable()
          }
        }
        .frame(maxWidth: 1200, alignment: .leading)
        .padding(60)
        .frame(maxWidth: .infinity)
      }
    }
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

private struct DescriptionButtonStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    FocusPlatter(configuration: configuration)
  }

  private struct FocusPlatter: View {
    let configuration: Configuration
    @Environment(\.isFocused) private var isFocused

    var body: some View {
      configuration.label
        .background {
          RoundedRectangle(cornerRadius: 16)
            .fill(.white.opacity(isFocused ? 0.15 : 0))
            .padding(-20)
        }
        .scaleEffect(configuration.isPressed ? 0.98 : isFocused ? 1.02 : 1)
        .animation(.easeOut(duration: 0.15), value: isFocused)
        .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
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
    var descriptionParagraphs: [AttributedString] = []
    var duration: Double = 0
    var progress: Double = 0
    var currentTime: Double = 0
    var chapters: [ChapterItem] = []
    var isLoading = true

    var formattedDuration: String {
      Duration.seconds(duration).formatted(.units(allowed: [.hours, .minutes], width: .narrow))
    }

    var descriptionPreview: AttributedString {
      descriptionParagraphs.reduce(into: AttributedString()) { result, paragraph in
        if !result.characters.isEmpty {
          result.append(AttributedString("\n\n"))
        }
        result.append(paragraph)
      }
    }

    func onAppear() {}
    func onPlayTapped() {}
    func onChapterTapped(_ chapter: ChapterItem) {}
  }
}
