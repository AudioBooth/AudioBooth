import API
import Combine
import Foundation

final class TVAuthenticationBannerViewModel: TVAuthenticationBannerView.Model {
  private let audiobookshelf = Audiobookshelf.shared

  override func onSignInTapped() {
    guard let server = audiobookshelf.authentication.server else { return }

    let model = TVLoginViewModel(existingServerID: server.id)
    model.onComplete = { [weak self] in
      self?.showSignIn = false
      self?.onReauthenticated?()
    }

    loginModel = model
    showSignIn = true
  }

  override func onSignInDismissed() {
    loginModel = nil
  }
}
