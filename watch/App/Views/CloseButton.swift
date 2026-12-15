import SwiftUI

extension View {
    /// A way out of a full-screen game on the iPhone (watchOS adds its own).
    func closeButton() -> some View { modifier(CloseButton()) }
}

private struct CloseButton: ViewModifier {
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        #if os(iOS)
        content.overlay(alignment: .topLeading) {
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(.black.opacity(0.45), in: Circle())
            }
            .padding(.leading, 16)
            .padding(.top, 4)
            .accessibilityLabel("Close")
        }
        #else
        content
        #endif
    }
}
