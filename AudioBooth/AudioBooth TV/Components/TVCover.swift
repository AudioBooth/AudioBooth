import NukeUI
import SwiftUI

struct TVCover: View {
  let url: URL?
  var progress: Double?
  var sequence: String?

  var body: some View {
    LazyImage(url: url) { state in
      if let image = state.image {
        image
          .resizable()
          .aspectRatio(contentMode: .fit)
      } else if state.isLoading {
        ProgressView()
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .background(Color.gray.opacity(0.2))
      } else {
        Image(systemName: "book.closed.fill")
          .font(.largeTitle)
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .background(Color.gray.opacity(0.2))
      }
    }
    .aspectRatio(1, contentMode: .fit)
    .overlay(alignment: .topLeading) {
      progressOverlay
    }
    .overlay(alignment: .topTrailing) {
      sequenceBadge
    }
    .clipShape(RoundedRectangle(cornerRadius: 12))
  }

  @ViewBuilder
  private var progressOverlay: some View {
    if let progress, progress > 0 {
      if progress > 0.99 {
        ZStack(alignment: .topLeading) {
          Color.black.opacity(0.4)
          Image(systemName: "checkmark.circle.fill")
            .font(.callout)
            .foregroundStyle(.white)
            .background(Color.black.opacity(0.6))
            .clipShape(.circle)
            .padding(6)
        }
      } else {
        Text(progress.formatted(.percent.precision(.fractionLength(0))))
          .font(.caption2)
          .fontWeight(.medium)
          .foregroundStyle(.white)
          .padding(.vertical, 3)
          .padding(.horizontal, 6)
          .background(Color.black.opacity(0.6))
          .clipShape(.capsule)
          .padding(6)
      }
    }
  }

  @ViewBuilder
  private var sequenceBadge: some View {
    if let sequence, !sequence.isEmpty {
      Text(verbatim: "#\(sequence)")
        .font(.caption2)
        .fontWeight(.medium)
        .foregroundStyle(.white)
        .padding(.vertical, 3)
        .padding(.horizontal, 6)
        .background(Color.black.opacity(0.6))
        .clipShape(.capsule)
        .padding(6)
    }
  }
}
