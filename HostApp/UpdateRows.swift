import RemoteKit
import SwiftUI

struct UpdateRows: View {
    @Bindable var updater: Updater

    var body: some View {
        Toggle(isOn: $updater.isAutomatic) {
            Text("자동으로 업데이트")
            Text("iPhone이 연결되어 있지 않을 때 설치하고 앱을 다시 엽니다.")
        }
        LabeledContent {
            if case .available = updater.status {
                Button("설치") { Task { await updater.installFound() } }
            } else {
                Button("지금 확인") { Task { await updater.check() } }.disabled(updater.isWorking)
            }
        } label: {
            Text("버전 \(updater.current?.description ?? "")")
            if let detail { Text(detail) }
        }
    }

    private var detail: String? {
        switch updater.status {
        case nil: nil
        case .upToDate: "최신 버전입니다."
        case .checking: "새 버전을 확인하는 중입니다."
        case .available(let version) where version.major != updater.current?.major:
            "새 버전(\(version))이 있습니다. iPhone 앱도 함께 업데이트해야 접속할 수 있습니다."
        case .available(let version): "새 버전(\(version))이 있습니다."
        case .waiting(let version): "새 버전(\(version))을 받았습니다. iPhone 연결이 끝나면 설치합니다."
        case .installing(let version): "새 버전(\(version))을 설치하는 중입니다."
        case .failed(let reason): "업데이트하지 못했습니다. \(reason)"
        }
    }
}
