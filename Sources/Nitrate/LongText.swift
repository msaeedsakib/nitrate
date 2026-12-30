import SwiftUI

/// A field for a text of any length, with a hint while it is empty.
struct LongText: View {
    let label: String
    let hint: String
    @Binding var text: String
    let height: Double

    var body: some View {
        TextEditor(text: $text)
            .font(.body)
            .scrollContentBackground(.hidden)
            .frame(height: height)
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text(hint)
                        .foregroundStyle(Color(.placeholderTextColor))
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }
            }
            .accessibilityLabel(label)
    }
}
