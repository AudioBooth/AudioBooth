import API
import Combine
import SwiftUI

struct TVServerPickerView: View {
  @ObservedObject var model: Model

  var body: some View {
    VStack(spacing: 40) {
      if model.showLibraryPicker {
        libraryPicker
      } else {
        serverPicker
      }
    }
    .padding(80)
  }

  var serverPicker: some View {
    VStack(spacing: 40) {
      Text("Select a Connection")
        .font(.title)

      LazyVGrid(columns: [GridItem(.adaptive(minimum: 300))], spacing: 30) {
        ForEach(model.servers) { server in
          Button {
            model.onServerSelected(server)
          } label: {
            VStack(spacing: 12) {
              Image(systemName: "server.rack")
                .font(.system(size: 40))
              Text(server.username ?? server.name)
                .font(.headline)
              if server.username != nil {
                Text(server.name)
                  .font(.caption)
                  .foregroundStyle(.secondary)
              }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(40)
          }
          .disabled(model.isLoading)
        }
      }
      .frame(maxWidth: 900)

      if let error = model.error {
        Text(error)
          .foregroundStyle(.red)
          .multilineTextAlignment(.center)
      }
    }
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
  }
}

extension TVServerPickerView {
  @Observable
  class Model: ObservableObject {
    struct ServerItem: Identifiable {
      let id: String
      let name: String
      let username: String?
    }

    var servers: [ServerItem]
    var libraries: [Library] = []
    var showLibraryPicker = false
    var isLoading = false
    var error: String?
    var onComplete: (() -> Void)?

    init(servers: [ServerItem] = []) {
      self.servers = servers
    }

    func onServerSelected(_ server: ServerItem) {}
    func onLibrarySelected(_ library: Library) {}
  }
}
