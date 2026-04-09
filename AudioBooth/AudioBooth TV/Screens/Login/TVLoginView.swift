import API
import Combine
import SwiftUI

struct TVLoginView: View {
  @ObservedObject var model: Model

  var body: some View {
    NavigationStack {
      Group {
        if model.showLibraryPicker {
          libraryPicker
        } else {
          loginForm
        }
      }
      .navigationTitle("AudioBooth")
    }
  }

  var loginForm: some View {
    VStack(spacing: 40) {
      Image(systemName: "headphones")
        .font(.system(size: 80))
        .foregroundStyle(.tint)

      VStack(spacing: 20) {
        TextField("Server URL", text: $model.serverURL)
          .autocorrectionDisabled()
          .font(.caption)
        TextField("Username", text: $model.username)
          .autocorrectionDisabled()
        SecureField("Password", text: $model.password)
      }
      .frame(maxWidth: 600)

      if let error = model.error {
        Text(error)
          .foregroundStyle(.red)
          .multilineTextAlignment(.center)
      }

      Button(action: model.onLoginTapped) {
        if model.isLoading {
          ProgressView()
        } else {
          Text("Connect")
        }
      }
      .disabled(model.isLoading || model.serverURL.isEmpty || model.username.isEmpty)
    }
    .padding(80)
  }

  var libraryPicker: some View {
    VStack(spacing: 40) {
      Text("Select a Library")
        .font(.title)

      LazyVGrid(columns: [GridItem(.adaptive(minimum: 300))], spacing: 30) {
        ForEach(model.libraries, id: \.id) { library in
          Button {
            model.onLibrarySelected(library)
          } label: {
            VStack(spacing: 12) {
              Image(systemName: library.mediaType == .book ? "books.vertical" : "mic")
                .font(.system(size: 40))
              Text(library.name)
                .font(.headline)
            }
            .frame(maxWidth: .infinity)
            .padding(40)
          }
        }
      }
      .frame(maxWidth: 900)
    }
    .padding(80)
  }
}

extension TVLoginView {
  @Observable
  class Model: ObservableObject {
    var serverURL: String
    var username: String
    var password: String
    var isLoading: Bool
    var error: String?
    var showLibraryPicker: Bool
    var libraries: [Library]

    func onLoginTapped() {}
    func onLibrarySelected(_ library: Library) {}

    init(
      serverURL: String = "",
      username: String = "",
      password: String = "",
      isLoading: Bool = false,
      error: String? = nil,
      showLibraryPicker: Bool = false,
      libraries: [Library] = []
    ) {
      self.serverURL = serverURL
      self.username = username
      self.password = password
      self.isLoading = isLoading
      self.error = error
      self.showLibraryPicker = showLibraryPicker
      self.libraries = libraries
    }
  }
}
