import RemoteKit
import SwiftUI

struct HostView: View {
    @Bindable var model: HostModel
    @State private var showsCode = false
    @State private var confirmsReset = false
    @State private var didCopy = false

    var body: some View {
        Form {
            Section { statusRow }
            if !model.canRecordScreen || !model.canControl {
                Section("필요한 권한") { permissionRows }
            }
            Section("iPhone 연결") { pairingRows }
            Section {
                LabeledContent("Tailscale 주소", value: model.tailscaleAddress ?? "연결되지 않음")
                Toggle(isOn: $model.allowsLAN) {
                    Text("같은 네트워크(LAN)에서도 접속 허용")
                    Text("끄면 Tailscale로 연결된 기기만 접속할 수 있습니다.")
                }
                Toggle("로그인할 때 자동으로 열기", isOn: $model.opensAtLogin)
            } header: {
                Text("접속 설정")
            } footer: {
                Text("공유가 켜져 있는 동안 맥은 자동으로 잠자지 않습니다.")
                    .foregroundStyle(.secondary)
            }
            if model.updater.isSupported {
                Section("업데이트") { UpdateRows(updater: model.updater) }
            }
            if let error = model.errorMessage {
                Section { Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red) }
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
        .task {
            while !Task.isCancelled {
                model.refresh()
                try? await Task.sleep(for: .seconds(2))
            }
        }
        .confirmationDialog("페어링을 초기화할까요?", isPresented: $confirmsReset) {
            Button("초기화", role: .destructive) { model.resetPairing() }
        } message: {
            Text("지금까지 연결한 모든 iPhone의 접속이 차단됩니다. 다시 사용하려면 새 QR 코드를 스캔해야 합니다.")
        }
    }

    private var statusRow: some View {
        HStack(spacing: 12) {
            Image(systemName: statusStyle.symbol)
                .font(.title2)
                .foregroundStyle(statusStyle.color)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(statusStyle.title).font(.headline)
                Text(statusStyle.detail).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if model.deviceName != nil {
                Button("연결 끊기") { model.disconnect() }
            }
            Toggle("공유", isOn: $model.isSharing).labelsHidden().toggleStyle(.switch)
        }
        .padding(.vertical, 4)
    }

    private var statusStyle: (symbol: String, color: Color, title: String, detail: String) {
        if let name = model.deviceName {
            return ("iphone.radiowaves.left.and.right", .green, "\(name) 연결됨", "iPhone에서 이 맥을 보고 있습니다.")
        }
        switch model.status {
        case .stopped:
            return ("pause.circle.fill", .secondary, "공유 꺼짐", "iPhone에서 접속할 수 없습니다.")
        case .needsTailscale:
            return ("exclamationmark.triangle.fill", .orange, "Tailscale 연결 필요",
                    "Tailscale을 켜거나 아래에서 LAN 접속을 허용하세요.")
        case .listening:
            return ("checkmark.circle.fill", .green, "연결 대기 중", "iPhone에서 접속할 수 있습니다.")
        case .failed(let reason):
            return ("xmark.octagon.fill", .red, "접속을 받을 수 없음", reason)
        }
    }

    @ViewBuilder private var permissionRows: some View {
        if !model.canRecordScreen {
            permissionRow(
                "화면 및 시스템 오디오 녹음", detail: "맥 화면을 iPhone에 보냅니다. 허용한 뒤 앱을 다시 열어야 합니다.",
                action: model.requestScreenRecording
            )
        }
        if !model.canControl {
            permissionRow(
                "손쉬운 사용", detail: "iPhone에서 보낸 포인터와 키보드 입력을 적용합니다.",
                action: model.requestControl
            )
        }
    }

    private func permissionRow(_ title: String, detail: String, action: @escaping () -> Void) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Button("허용하기", action: action)
        }
    }

    @ViewBuilder private var pairingRows: some View {
        if let link = model.pairingLink {
            if showsCode || !model.hasPaired {
                VStack(spacing: 12) {
                    if let code = QRCode.image(for: link.absoluteString) {
                        Image(nsImage: code)
                            .interpolation(.none)
                            .resizable()
                            .frame(width: 200, height: 200)
                            .padding(10)
                            .background(.white, in: .rect(cornerRadius: 12))
                            .accessibilityLabel("페어링 QR 코드")
                    }
                    Text("iPhone의 Remote Controller 앱에서 이 코드를 스캔하세요.\n코드를 가진 사람은 이 맥을 조작할 수 있으므로 공유하지 마세요.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
            HStack {
                if model.hasPaired {
                    Button(showsCode ? "QR 코드 숨기기" : "QR 코드 보기") { showsCode.toggle() }
                }
                Button(didCopy ? "복사됨" : "연결 링크 복사") {
                    model.copyPairingLink()
                    didCopy = true
                    Task {
                        try? await Task.sleep(for: .seconds(2))
                        didCopy = false
                    }
                }
                Spacer()
                Button("페어링 초기화…", role: .destructive) { confirmsReset = true }
            }
        } else {
            Text("이 맥의 네트워크 주소를 찾을 수 없습니다.").foregroundStyle(.secondary)
        }
    }
}
