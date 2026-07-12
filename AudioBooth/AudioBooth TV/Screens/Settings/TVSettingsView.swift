import API
import Combine
import SwiftUI

struct TVSettingsView: View {
  @ObservedObject var model: Model

  var body: some View {
    ScrollView {
      VStack(spacing: 60) {
        librarySection
        connectionsSection

        Button(action: model.onClearCacheTapped) {
          Label("Clear Image Cache (\(model.cacheSize))", systemImage: "sparkles")
        }
        .disabled(model.isClearingCache)
      }
      .padding(80)
    }
    .onAppear(perform: model.onAppear)
    .alert("Clear Image Cache?", isPresented: $model.showClearCacheConfirmation) {
      Button("Cancel", role: .cancel) {}
      Button("Clear", role: .destructive, action: model.onConfirmClearCache)
    } message: {
      Text("This will clear all cached cover images. They will be re-downloaded as needed.")
    }
    .confirmationDialog(
      "",
      isPresented: $model.showConnectionActions,
      titleVisibility: .hidden
    ) {
      if let server = model.selectedServer {
        if server.id != model.currentServerID {
          Button("Switch to This Connection", action: model.onSwitchConnection)
        }
        Button("Log Out", role: .destructive, action: model.onLogoutConnection)
        Button("Cancel", role: .cancel) {}
      }
    }
    .fullScreenCover(isPresented: $model.showAddConnection, onDismiss: model.onAddConnectionDismissed) {
      if let addConnectionModel = model.addConnectionModel {
        TVLoginView(model: addConnectionModel)
          .presentationBackground(.thickMaterial)
      }
    }
  }

  var connectionsSection: some View {
    VStack(spacing: 12) {
      Text("Connections")
        .font(.title3)
        .foregroundStyle(.secondary)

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
            .overlay(alignment: .topTrailing) {
              if server.id == model.currentServerID {
                Image(systemName: "checkmark.circle.fill")
                  .font(.title3)
                  .foregroundStyle(.tint)
                  .padding(16)
              }
            }
          }
        }

        Button(action: model.onAddConnectionTapped) {
          VStack(spacing: 12) {
            Image(systemName: "plus")
              .font(.system(size: 40))
            Text("Add Connection")
              .font(.headline)
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .padding(40)
        }
      }
      .frame(maxWidth: 900)
    }
  }

  var librarySection: some View {
    VStack(spacing: 12) {
      Text("Library")
        .font(.title3)
        .foregroundStyle(.secondary)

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
            .overlay(alignment: .topTrailing) {
              if library.id == model.currentLibraryID {
                Image(systemName: "checkmark.circle.fill")
                  .font(.title3)
                  .foregroundStyle(.tint)
                  .padding(16)
              }
            }
          }
        }
      }
      .frame(maxWidth: 900)
    }
  }
}

extension TVSettingsView {
  @Observable
  class Model: ObservableObject {
    struct ServerItem: Identifiable {
      let id: String
      let name: String
      let username: String?
    }

    var libraries: [Library] = []
    var currentLibraryID: String?
    var servers: [ServerItem] = []
    var currentServerID: String?
    var selectedServer: ServerItem?
    var showConnectionActions = false
    var showAddConnection = false
    var addConnectionModel: TVLoginView.Model?
    var cacheSize = "0 bytes"
    var isClearingCache = false
    var showClearCacheConfirmation = false

    func onAppear() {}
    func onLibrarySelected(_ library: Library) {}
    func onServerSelected(_ server: ServerItem) {}
    func onSwitchConnection() {}
    func onLogoutConnection() {}
    func onAddConnectionTapped() {}
    func onAddConnectionDismissed() {}
    func onClearCacheTapped() {}
    func onConfirmClearCache() {}
  }
}
