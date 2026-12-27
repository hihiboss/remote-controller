import SwiftUI

/// Regular text field with dictation, autocorrection and line breaks. The Mac receives the finished text.
struct ComposerView: View {
    @Binding var text: String
    let send: (_ pressesReturn: Bool) -> Void

    @AppStorage("composerPressesReturn") private var pressesReturn = false
    @Environment(\.dismiss) private var dismiss
    @FocusState private var isFocused: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                TextField("맥에 입력할 문장", text: $text, axis: .vertical)
                    .lineLimit(4...)
                    .focused($isFocused)
                    .padding(14)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 14))
                Toggle("보낸 뒤 Return 누르기", isOn: $pressesReturn)
            }
            .padding()
            .navigationTitle("문장 작성")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("보내기") {
                        send(pressesReturn)
                        dismiss()
                    }
                    .disabled(text.isEmpty)
                }
            }
        }
        .onAppear { isFocused = true }
    }
}
