import Combine
import SwiftUI

struct AddRouteSheet: View {
  @ObservedObject var model: Model
  @FocusState private var isFocused: Bool
  @State private var height: CGFloat = 300

  var body: some View {
    VStack(spacing: 16) {
      Text("Add Route")
        .font(.title3)
        .fontWeight(.semibold)
        .padding(.top, 16)

      if !model.isTypingScheme {
        Picker("Protocol", selection: $model.scheme) {
          Text(verbatim: "https://").tag(ServerView.Model.ServerScheme.https)
          Text(verbatim: "http://").tag(ServerView.Model.ServerScheme.http)
        }
        .pickerStyle(.segmented)
      }

      VStack(spacing: 0) {
        TextField("Server URL", text: $model.address)
          .keyboardType(.URL)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .focused($isFocused)
          .submitLabel(.done)
          .onSubmit(model.onAddTapped)
          .padding()

        Divider()
          .padding(.leading)

        TextField("Port (optional)", text: $model.port)
          .keyboardType(.numberPad)
          .padding()
      }
      .background(.regularMaterial, in: .rect(cornerRadius: 12))

      if let error = model.error {
        Text(error)
          .font(.footnote)
          .foregroundStyle(.red)
          .frame(maxWidth: .infinity, alignment: .leading)
      }

      Button(action: model.onAddTapped) {
        Group {
          if model.isVerifying {
            ProgressView()
          } else {
            Text("Add")
          }
        }
        .frame(maxWidth: .infinity)
      }
      .buttonStyle(.borderedProminent)
      .controlSize(.large)
      .disabled(model.address.isEmpty)
    }
    .disabled(model.isVerifying)
    .padding()
    .fixedSize(horizontal: false, vertical: true)
    .onGeometryChange(for: CGFloat.self, of: \.size.height) { newHeight in
      withAnimation { height = newHeight }
    }
    .frame(maxHeight: .infinity, alignment: .top)
    .presentationDetents([.height(height)])
    .presentationDragIndicator(.visible)
    .onAppear { isFocused = true }
    .onDisappear(perform: model.onDisappear)
  }
}

extension AddRouteSheet {
  @Observable
  class Model: ObservableObject, Identifiable {
    let id = UUID()

    var scheme: ServerView.Model.ServerScheme
    var address: String
    var port: String
    var isVerifying: Bool
    var error: String?

    var isTypingScheme: Bool {
      let lowercased = address.lowercased()
      return lowercased.hasPrefix("https://") || lowercased.hasPrefix("http://")
    }

    func onAddTapped() {}
    func onDisappear() {}

    init(
      scheme: ServerView.Model.ServerScheme = .https,
      address: String = "",
      port: String = "",
      isVerifying: Bool = false,
      error: String? = nil
    ) {
      self.scheme = scheme
      self.address = address
      self.port = port
      self.isVerifying = isVerifying
      self.error = error
    }
  }
}

#Preview {
  Text(verbatim: "")
    .sheet(isPresented: .constant(true)) {
      AddRouteSheet(model: .init(address: "192.168.1.10", error: "Invalid URL"))
    }
}
