import API
import SwiftUI

extension EnvironmentValues {
  @Entry var reauthenticate: () -> Void = {}
}

extension View {
  func handleReauthentication(of server: Server?, isEnabled: Bool) -> some View {
    modifier(ReauthenticationModifier(server: server, isEnabled: isEnabled))
  }
}

private struct ReauthenticationModifier: ViewModifier {
  let server: Server?
  let isEnabled: Bool

  @State private var showingAlert = false
  @State private var showingAuthentication = false

  func body(content: Content) -> some View {
    content
      .environment(\.reauthenticate) { showingAuthentication = true }
      .sheet(isPresented: $showingAuthentication) {
        if let server {
          NavigationStack {
            AuthenticationPage(model: AuthenticationViewModel(server: server))
              .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                  Button {
                    showingAuthentication = false
                  } label: {
                    Label("Close", systemImage: "xmark")
                  }
                  .tint(.primary)
                }
              }
          }
          .displaySheetScaled()
        }
      }
      .alert("Authentication Required", isPresented: $showingAlert) {
        Button("Cancel", role: .cancel) {}
        Button("Re-authenticate") {
          showingAuthentication = true
        }
      } message: {
        Text("You have been logged out. Log in again to keep streaming and syncing your progress.")
      }
      .onChange(of: server?.status) { _, status in
        showingAlert = isEnabled && status == .authenticationError
      }
  }
}
