import Combine
import Nuke
import NukeUI
import SwiftUI

struct Cover: View {
  let model: Model
  let style: Style
  let size: Size

  @ObservedObject private var preferences = UserPreferences.shared

  @State private var failedAttempts = 0
  @State private var reloadID = 0

  init(model: Model, style: Style = .standard, size: Size = .medium) {
    self.model = model
    self.style = style
    self.size = size
  }

  init(url: URL?, style: Style = .standard, size: Size = .medium) {
    self.model = Model(url: url)
    self.style = style
    self.size = size
  }

  private var effectiveStyle: Style {
    preferences.cardCoverDynamicRatio ? .plain : style
  }

  var body: some View {
    LazyImage(url: model.url) { state in
      if let image = state.image {
        image
          .resizable()
          .aspectRatio(contentMode: .fit)
      } else {
        placeholder
      }
    }
    .onCompletion { result in
      failedAttempts = result.isRetryableFailure ? failedAttempts + 1 : 0
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .aspectRatio(effectiveStyle == .standard ? 1 : nil, contentMode: .fit)
    .background {
      if effectiveStyle == .standard {
        LazyImage(url: model.url) { state in
          state.image?
            .resizable()
            .aspectRatio(contentMode: .fill)
            .blur(radius: 5)
            .opacity(0.3)
        }
      }
    }
    .overlay { downloadOverlay }
    .overlay(alignment: .bottom) {
      ProgressOverlay(progress: model.progress)
        .padding(size.progressPadding)
    }
    .clipShape(.rect(cornerRadius: preferences.cardCoverCornerRadius.value))
    .overlay {
      RoundedRectangle(cornerRadius: preferences.cardCoverCornerRadius.value)
        .strokeBorder(Color.gray.opacity(0.6), lineWidth: preferences.cardCoverBorderWidth.value)
    }
    .id(model.url)
    .id(reloadID)
    .task(id: failedAttempts) {
      guard (1...3).contains(failedAttempts) else { return }
      try? await Task.sleep(for: .seconds(1 << failedAttempts))
      guard !Task.isCancelled else { return }
      reloadID += 1
    }
    .onChange(of: model.url) { failedAttempts = 0 }
  }

  @ViewBuilder
  private var placeholder: some View {
    Color(.systemGray5)
      .overlay {
        RoundedRectangle(cornerRadius: 4)
          .stroke(Color.gray.opacity(0.4), lineWidth: 1)
          .padding(8)
      }
      .overlay {
        if let title = model.title, !title.isEmpty {
          Text(title)
            .font(.system(size: 9, weight: .medium))
            .lineLimit(3)
            .multilineTextAlignment(.center)
            .padding()
        } else {
          Image(systemName: "book.closed")
            .foregroundColor(.gray)
            .font(.title2)
        }
      }
      .overlay(alignment: .bottom) {
        if let author = model.author, !author.isEmpty {
          Text(author)
            .font(.system(size: 8))
            .foregroundColor(.secondary)
            .lineLimit(1)
            .padding()
        }
      }
  }

  @ViewBuilder
  private var downloadOverlay: some View {
    if let downloadProgress = model.downloadProgress {
      ZStack {
        Color.black.opacity(0.6)
        ProgressView(value: downloadProgress)
          .progressViewStyle(GaugeProgressViewStyle(tint: .white, lineWidth: 4))
          .frame(width: 20, height: 20)
      }
    }
  }
}

extension Result where Success == ImageResponse, Failure == Error {
  fileprivate var isRetryableFailure: Bool {
    guard case .failure(ImagePipeline.Error.dataLoadingFailed(let error)) = self else { return false }
    if case DataLoader.Error.statusCodeUnacceptable(let code) = error { return code >= 500 }
    return true
  }
}

extension Cover {
  enum Style {
    case standard
    case plain
  }

  enum Size {
    case small
    case medium

    var progressPadding: CGFloat {
      switch self {
      case .small: 2
      case .medium: 4
      }
    }
  }

  @Observable
  class Model: ObservableObject {
    var url: URL?
    var title: String?
    var author: String?
    var progress: Double?
    var downloadProgress: Double?

    init(
      url: URL?,
      title: String? = nil,
      author: String? = nil,
      progress: Double? = nil,
      downloadProgress: Double? = nil
    ) {
      self.url = url
      self.title = title
      self.author = author
      self.progress = progress
      self.downloadProgress = downloadProgress
    }
  }
}

#Preview("Cover - Standard") {
  Cover(
    model: Cover.Model(
      url: URL(string: "https://m.media-amazon.com/images/I/51YHc7SK5HL._SL500_.jpg")
    )
  )
  .frame(width: 120, height: 120)
  .shadow(radius: 2)
  .padding()
}

#Preview("Cover - Plain") {
  Cover(
    url: URL(string: "https://m.media-amazon.com/images/I/51YHc7SK5HL._SL500_.jpg"),
    style: .plain
  )
  .frame(width: 60, height: 60)
  .padding()
}

#Preview("Cover - Placeholder with Title") {
  Cover(
    model: Cover.Model(
      url: nil,
      title: "The Lord of the Rings",
      author: "J.R.R. Tolkien"
    )
  )
  .frame(width: 120, height: 120)
  .padding()
}

#Preview("Cover - Placeholder without Title") {
  Cover(url: nil)
    .frame(width: 120, height: 120)
    .padding()
}

#Preview("Cover - With Progress") {
  Cover(
    model: Cover.Model(
      url: URL(string: "https://m.media-amazon.com/images/I/51YHc7SK5HL._SL500_.jpg"),
      progress: 0.45
    )
  )
  .frame(width: 120, height: 120)
  .padding()
}

#Preview("Cover - Downloading") {
  Cover(
    model: Cover.Model(
      url: URL(string: "https://m.media-amazon.com/images/I/51YHc7SK5HL._SL500_.jpg"),
      downloadProgress: 0.65
    )
  )
  .frame(width: 120, height: 120)
  .padding()
}
