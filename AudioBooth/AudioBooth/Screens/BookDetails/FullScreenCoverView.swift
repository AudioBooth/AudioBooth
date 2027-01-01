import Nuke
import NukeUI
import SwiftUI
import UIKit

struct FullScreenCoverView: View {
  private let request: ImageRequest

  @Environment(\.dismiss) private var dismiss

  init(request: ImageRequest) {
    self.request = request
  }

  init(coverURL: URL) {
    self.init(request: ImageRequest(url: coverURL))
  }

  var body: some View {
    NavigationStack {
      LazyImage(request: request) { state in
        if let image = state.imageContainer?.image {
          ZoomableImageView(image: image)
        } else if state.error != nil {
          ContentUnavailableView("Failed to Load", systemImage: "exclamationmark.triangle")
            .environment(\.colorScheme, .dark)
        } else {
          ProgressView()
            .tint(.white)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .ignoresSafeArea()
      .background(Color.black)
      .toolbar {
        ToolbarItem(placement: .topBarTrailing) {
          Button {
            dismiss()
          } label: {
            Label("Close", systemImage: "xmark")
          }
        }
      }
      .toolbarBackground(.hidden, for: .navigationBar)
    }
  }
}

private final class ZoomableScrollView: UIScrollView {
  let imageView = UIImageView()
  private var fittedBounds = CGSize.zero

  override func layoutSubviews() {
    super.layoutSubviews()

    guard bounds.size != fittedBounds, let imageSize = imageView.image?.size else { return }
    fittedBounds = bounds.size
    zoomScale = 1

    let scale = min(bounds.width / imageSize.width, bounds.height / imageSize.height)
    contentSize = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
    imageView.frame = CGRect(origin: .zero, size: contentSize)
    centerImage()
  }

  func centerImage() {
    imageView.center = CGPoint(
      x: max(contentSize.width, bounds.width) / 2,
      y: max(contentSize.height, bounds.height) / 2
    )
  }
}

private struct ZoomableImageView: UIViewRepresentable {
  let image: UIImage

  func makeUIView(context: Context) -> ZoomableScrollView {
    let scrollView = ZoomableScrollView()
    scrollView.delegate = context.coordinator
    scrollView.minimumZoomScale = 1.0
    scrollView.maximumZoomScale = 4.0
    scrollView.showsVerticalScrollIndicator = false
    scrollView.showsHorizontalScrollIndicator = false
    scrollView.backgroundColor = .black
    scrollView.contentInsetAdjustmentBehavior = .never

    let imageView = scrollView.imageView
    imageView.image = image
    imageView.isUserInteractionEnabled = true

    scrollView.addSubview(imageView)

    let doubleTap = UITapGestureRecognizer(
      target: context.coordinator,
      action: #selector(Coordinator.handleDoubleTap(_:))
    )
    doubleTap.numberOfTapsRequired = 2
    scrollView.addGestureRecognizer(doubleTap)

    return scrollView
  }

  func updateUIView(_ scrollView: ZoomableScrollView, context: Context) {
    scrollView.imageView.image = image
  }

  func makeCoordinator() -> Coordinator {
    Coordinator()
  }

  class Coordinator: NSObject, UIScrollViewDelegate {
    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
      (scrollView as? ZoomableScrollView)?.imageView
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
      (scrollView as? ZoomableScrollView)?.centerImage()
    }

    @objc func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
      guard let scrollView = gesture.view as? ZoomableScrollView else { return }

      if scrollView.zoomScale > 1.0 {
        scrollView.setZoomScale(1.0, animated: true)
      } else {
        let location = gesture.location(in: scrollView.imageView)
        let zoomRect = CGRect(
          x: location.x - 50,
          y: location.y - 50,
          width: 100,
          height: 100
        )
        scrollView.zoom(to: zoomRect, animated: true)
      }
    }
  }
}
