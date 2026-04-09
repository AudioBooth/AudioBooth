import API
import Combine
import SwiftUI

struct TVSettingsView: View {
  @ObservedObject var model: Model

  var body: some View {
    VStack(spacing: 60) {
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

      Button(role: .destructive) {
        model.onLogoutTapped()
      } label: {
        Label("Log Out", systemImage: "rectangle.portrait.and.arrow.right")
      }
    }
    .padding(80)
    .onAppear(perform: model.onAppear)
  }
}

extension TVSettingsView {
  @Observable
  class Model: ObservableObject {
    var libraries: [Library]
    var currentLibraryID: String?

    func onAppear() {}
    func onLibrarySelected(_ library: Library) {}
    func onLogoutTapped() {}

    init(
      libraries: [Library] = [],
      currentLibraryID: String? = nil
    ) {
      self.libraries = libraries
      self.currentLibraryID = currentLibraryID
    }
  }
}
