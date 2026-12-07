import SwiftUI

struct BookPlayerTranscriptLayout: View {
  @ObservedObject var model: BookPlayer.Model
  @ObservedObject var transcript: TranscriptView.Model
  let namespace: Namespace.ID?

  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  @State private var controlsHeight: CGFloat = 0

  var body: some View {
    VStack(spacing: 0) {
      compactHeader
        .zIndex(1)

      TranscriptView(model: transcript, bottomInset: controlsHeight)
        .overlay(alignment: .bottom) {
          VStack(spacing: 16) {
            BookPlayerPlaybackSection(model: model)
            BookPlayerControlBar(model: model)
          }
          .disabled(model.isLoading)
          .contentShape(.rect)
          .onGeometryChange(for: CGFloat.self, of: \.size.height) { controlsHeight = $0 }
          .offset(y: transcript.isCollapsed && !reduceMotion ? 60 : 0)
          .opacity(transcript.isCollapsed ? 0 : 1)
          .allowsHitTesting(!transcript.isCollapsed)
          .accessibilityHidden(transcript.isCollapsed)
        }
    }
    .frame(maxWidth: 800)
    .animation(.easeInOut(duration: 0.3), value: transcript.isCollapsed)
    .onAppear(perform: transcript.onAppear)
  }

  private var compactHeader: some View {
    HStack(spacing: 12) {
      Cover(url: model.coverURL, style: .plain)
        .matchedCover(in: namespace)
        .frame(width: 56, height: 56)
        .accessibilityHidden(true)

      VStack(alignment: .leading, spacing: 2) {
        Text(model.title)
          .font(.headline)
          .foregroundStyle(.white)

        if let chapters = model.chapters, chapters.chapters.count > 1, let chapter = chapters.current {
          Button(action: {
            Haptics.impact(.soft)
            chapters.isPresented = true
          }) {
            Label(chapter.title, systemImage: "list.bullet")
              .font(.subheadline)
              .foregroundStyle(.white.opacity(0.7))
          }
          .buttonStyle(.plain)
        } else if let author = model.author {
          Text(author)
            .font(.subheadline)
            .foregroundStyle(.white.opacity(0.7))
        }
      }
      .lineLimit(1)
      .frame(maxWidth: .infinity, alignment: .leading)

      if !model.isLocked {
        TranscriptToggle(model: transcript)
      }
    }
    .padding(.top, 8)
  }
}
