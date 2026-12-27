import RemoteKit
import SwiftUI
import VisionKit

struct AddMacView: View {
    let onAdd: (PairingInfo) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var showsInvalidLink = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                scanner
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipShape(.rect(cornerRadius: 20))
                Text("맥의 Remote Controller Host 창에 있는 QR 코드를 비추세요.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                PasteButton(payloadType: String.self) { strings in
                    let link = strings.first?.trimmingCharacters(in: .whitespacesAndNewlines)
                    add(link.flatMap(URL.init(string:)))
                }
                .buttonBorderShape(.capsule)
                Text("맥에서 복사한 연결 링크를 붙여 넣을 수도 있습니다.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding()
            .navigationTitle("맥 추가")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() } }
            }
            .alert("연결 링크가 아닙니다", isPresented: $showsInvalidLink) {
            } message: {
                Text("맥에서 ‘연결 링크 복사’를 누른 뒤 다시 붙여 넣으세요.")
            }
        }
    }

    @ViewBuilder private var scanner: some View {
        if DataScannerViewController.isSupported {
            CodeScanner { text in
                if let pairing = URL(string: text).flatMap(PairingInfo.init(url:)) { onAdd(pairing) }
            }
        } else {
            ContentUnavailableView("카메라를 사용할 수 없습니다", systemImage: "camera.fill")
                .background(.quaternary)
        }
    }

    private func add(_ url: URL?) {
        if let pairing = url.flatMap(PairingInfo.init(url:)) { onAdd(pairing) } else { showsInvalidLink = true }
    }
}

private struct CodeScanner: UIViewControllerRepresentable {
    let onScan: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])], isHighlightingEnabled: true
        )
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        try? scanner.startScanning()
    }

    func makeCoordinator() -> Coordinator { Coordinator(onScan: onScan) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        private let onScan: (String) -> Void

        init(onScan: @escaping (String) -> Void) { self.onScan = onScan }

        func dataScanner(
            _ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]
        ) {
            for case .barcode(let code) in items {
                if let text = code.payloadStringValue { onScan(text) }
            }
        }
    }
}
