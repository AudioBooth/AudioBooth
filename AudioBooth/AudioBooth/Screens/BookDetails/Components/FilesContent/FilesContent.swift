import Combine
import Nuke
import SwiftUI

struct FilesContent: View {
  @Environment(\.appTheme) var theme
  @ObservedObject var model: Model

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      ForEach(model.files) { file in
        Button(action: { model.onFileTapped(file) }) {
          HStack {
            Image(systemName: file.kind.icon)
              .foregroundColor(Color.accentColor)
              .frame(width: 24)

            VStack(alignment: .leading, spacing: 4) {
              Text(file.filename)
                .font(.subheadline)
                .foregroundColor(.primary)
                .multilineTextAlignment(.leading)

              Text(
                file.size.formatted(
                  .byteCount(
                    style: .file,
                    allowedUnits: [.kb, .mb, .gb]
                  )
                )
              )
              .font(.caption)
              .foregroundColor(.secondary)
            }

            Spacer()

            Image(systemName: "chevron.right")
              .font(.caption)
              .foregroundColor(.secondary)
          }
          .padding(.vertical, 8)
        }
        .contextMenu {
          if let shareItem = file.shareItem {
            ShareLink(item: shareItem, preview: SharePreview(file.filename)) {
              Label("Share", systemImage: "square.and.arrow.up")
            }
          }
        }
      }
    }
    .padding()
    .background(theme.colors.background.card)
    .cornerRadius(8)
    .fullScreenCover(item: $model.ebookReader) { readerModel in
      EbookReaderContainer(model: readerModel)
    }
    .fullScreenCover(item: $model.openedImage) { image in
      FullScreenCoverView(request: image.request)
    }
  }
}

extension FilesContent {
  @Observable
  class Model: ObservableObject {
    var files: [File]
    var ebookReader: EbookReaderView.Model?
    var openedImage: OpenedImage?

    func onFileTapped(_ file: File) {}

    init(files: [File]) {
      self.files = files
    }
  }

  struct File: Identifiable {
    enum Kind {
      case ebook
      case image

      var icon: String {
        switch self {
        case .ebook: "book.closed.fill"
        case .image: "photo"
        }
      }
    }

    let kind: Kind
    let filename: String
    let size: Int64
    let ino: String
    let updatedAt: Date
    var shareItem: BookShareItem? = nil

    var id: String { ino }
  }

  struct OpenedImage: Identifiable {
    let id: String
    let request: ImageRequest
  }
}
