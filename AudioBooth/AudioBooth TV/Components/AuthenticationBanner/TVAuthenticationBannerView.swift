import API
import Combine
import SwiftUI

struct TVAuthenticationBannerView: View {
  @ObservedObject var model: Model

  @FocusState private var isSignInFocused: Bool

  var body: some View {
    HStack(spacing: 30) {
      Image(systemName: "exclamationmark.triangle.fill")
        .font(.title2)
        .foregroundStyle(.yellow)

      VStack(alignment: .leading, spacing: 6) {
        Text("Sign-In Expired")
          .font(.headline)
        Text("Your session has expired, so your library can't be loaded.")
          .font(.caption)
          .foregroundStyle(.secondary)
      }

      Spacer(minLength: 30)

      Button("Sign In Again", action: model.onSignInTapped)
        .focused($isSignInFocused)
    }
    .padding(30)
    .background(.thickMaterial, in: RoundedRectangle(cornerRadius: 24))
    .padding(.horizontal, 80)
    .padding(.bottom, 60)
    .focusSection()
    .task {
      await Task.yield()
      isSignInFocused = true
    }
    .fullScreenCover(isPresented: $model.showSignIn, onDismiss: model.onSignInDismissed) {
      if let loginModel = model.loginModel {
        TVLoginView(model: loginModel)
          .presentationBackground(.thickMaterial)
      }
    }
  }
}

extension TVAuthenticationBannerView {
  @Observable
  class Model: ObservableObject {
    var showSignIn = false
    var loginModel: TVLoginView.Model?
    var onReauthenticated: (() -> Void)?

    func onSignInTapped() {}
    func onSignInDismissed() {}
  }
}
