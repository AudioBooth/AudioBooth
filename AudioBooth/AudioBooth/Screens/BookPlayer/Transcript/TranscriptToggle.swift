import SwiftUI

struct TranscriptToggle: View {
  let model: TranscriptView.Model

  var body: some View {
    Button(action: {
      Haptics.impact(.soft)
      model.onToggleTapped()
    }) {
      Image(systemName: model.isShown ? "quote.bubble.fill" : "quote.bubble")
        .font(.system(size: 13, weight: .bold))
        .foregroundStyle(.white)
        .frame(width: 36, height: 36)
        .background(Color.black.opacity(0.7), in: .circle)
        .padding(4)
        .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(model.isShown ? Text("Hide Transcript") : Text("Show Transcript"))
  }
}
