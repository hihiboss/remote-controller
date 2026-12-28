import RemoteKit
import SwiftUI

struct SessionView: View {
    let mac: SavedMac
    @State private var model: SessionModel
    @State private var showsKeyboard = false
    @State private var toolbarInset: CGFloat = 0
    @State private var bottomInset: CGFloat = 0
    @State private var showsComposer = false
    @State private var draft = ""
    @State private var showsGuide = false
    /// Set while the app is in the background and until the owner is confirmed again.
    @State private var leftAt: Date?
    @State private var isConfirming = false
    @AppStorage("confirmsOwner") private var confirmsOwner = true
    @AppStorage("didShowGestureGuide") private var didShowGestureGuide = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    init(mac: SavedMac, store: MacStore) {
        self.mac = mac
        _model = State(initialValue: SessionModel(mac: mac, store: store))
    }

    var body: some View {
        GeometryReader { screen in
            ZStack(alignment: .bottom) {
                RemoteScreen(
                    model: model, displaySize: model.displaySize,
                    toolbarInset: toolbarInset, bottomInset: bottomInset
                )
                .ignoresSafeArea()
                KeyboardInput(model: model, isActive: $showsKeyboard).frame(width: 0, height: 0)
                statusOverlay
                TopMessages(model: model)
                SessionToolbar(
                    model: model, showsKeyboard: $showsKeyboard, showsComposer: $showsComposer,
                    showsGuide: $showsGuide
                ) { dismiss() }
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { top in
                        let fullHeight = screen.frame(in: .global).maxY + screen.safeAreaInsets.bottom
                        bottomInset = max(fullHeight - top, 0)
                        if !showsKeyboard { toolbarInset = bottomInset }
                    }
            }
        }
        .background(.black)
        .overlay {
            // Also hides the Mac in the app switcher.
            if leftAt != nil {
                Image(systemName: "lock.fill")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.black)
                    .ignoresSafeArea()
            }
        }
        .preferredColorScheme(.dark)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            model.connect()
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            model.playsSound = false
            model.disconnect()
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active: Task { await resume() }
            case .background:
                leftAt = leftAt ?? Date()
                model.disconnect()
            default: break
            }
        }
        .onChange(of: model.hasPicture) {
            if model.hasPicture, !didShowGestureGuide { showsGuide = true }
        }
        .sheet(isPresented: $showsGuide, onDismiss: { didShowGestureGuide = true }) {
            GestureGuide(mode: model.pointerMode).presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showsComposer) {
            ComposerView(text: $draft) { pressesReturn in
                if model.paste(draft, pressesReturn: pressesReturn) { draft = "" }
            }
            .presentationDetents([.medium, .large])
        }
    }

    /// Short trips to another app, for example to copy something, do not need a new check.
    private func resume() async {
        // The Face ID dialog itself makes the app inactive and active again.
        guard !isConfirming else { return }
        if let leftAt, Date().timeIntervalSince(leftAt) > 60, confirmsOwner {
            isConfirming = true
            defer { isConfirming = false }
            guard await OwnerCheck.confirm("\(mac.pairing.name)에 다시 접속합니다.") else { return dismiss() }
        }
        leftAt = nil
        model.connect()
    }

    @ViewBuilder private var statusOverlay: some View {
        Group {
            switch model.phase {
            case .connecting where model.isRefused, .reconnecting where model.isRefused:
                StatusCard(title: "맥이 접속을 받지 않습니다", detail: "맥에서 Remote Controller Host를 열고 공유를 켜면 바로 연결됩니다. iPhone의 Tailscale도 켜져 있어야 합니다.", isBusy: true)
            case .connecting:
                StatusCard(title: "\(mac.pairing.name)에 연결하는 중", detail: "연결되지 않으면 맥의 공유와 Tailscale이 켜져 있는지 확인하세요.", isBusy: true)
            case .reconnecting:
                StatusCard(title: "다시 연결하는 중", detail: nil, isBusy: true)
            case .keyRejected:
                StatusCard(title: "페어링이 해제되었습니다", detail: "맥에서 QR 코드를 열고 ‘맥 추가’로 다시 스캔하세요.", isBusy: false)
            case .replaced:
                StatusCard(title: HostIssue.replaced.title, detail: HostIssue.replaced.detail, isBusy: false)
            case .connected:
                if let issue = model.issue {
                    StatusCard(title: issue.title, detail: issue.detail, isBusy: false)
                } else if !model.hasPicture {
                    StatusCard(title: "화면을 불러오는 중", detail: nil, isBusy: true)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
    }
}

private extension HostIssue {
    var title: String {
        switch self {
        case .versionMismatch: "앱 버전이 다릅니다"
        case .screenRecordingPermission: "맥에 화면 녹음 권한이 필요합니다"
        case .accessibilityPermission: "맥에 손쉬운 사용 권한이 필요합니다"
        case .noDisplay: "맥 화면을 찾을 수 없습니다"
        case .replaced: "다른 기기가 이 맥에 연결했습니다"
        }
    }

    var detail: String {
        switch self {
        case .versionMismatch: "맥 앱과 iPhone 앱은 버전의 첫 숫자가 같아야 합니다. 버전이 낮은 앱을 업데이트하세요."
        case .screenRecordingPermission: "맥 앱의 ‘필요한 권한’에서 허용한 뒤 맥 앱을 다시 여세요."
        case .accessibilityPermission: "화면은 볼 수 있지만 조작할 수 없습니다. 맥 앱의 ‘필요한 권한’에서 허용하세요."
        case .noDisplay: "맥에 연결된 디스플레이를 확인하세요. 찾으면 자동으로 표시합니다."
        case .replaced: "이 iPhone에서 계속하려면 연결을 종료하고 맥을 다시 선택하세요."
        }
    }
}

private struct TopMessages: View {
    let model: SessionModel

    var body: some View {
        VStack(spacing: 8) {
            if let latency = model.slowLatency {
                Label("네트워크가 느립니다 · \(latency)ms", systemImage: "wifi.exclamationmark")
                    .modifier(MessageStyle())
            }
            if let notice = model.notice {
                Text(notice).lineLimit(2).modifier(MessageStyle())
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.snappy, value: model.notice)
        .animation(.snappy, value: model.slowLatency == nil)
        .allowsHitTesting(false)
    }

    private struct MessageStyle: ViewModifier {
        func body(content: Content) -> some View {
            content
                .font(.subheadline)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.regularMaterial, in: .capsule)
                .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}

private struct StatusCard: View {
    let title: String
    let detail: String?
    let isBusy: Bool

    var body: some View {
        VStack(spacing: 10) {
            if isBusy { ProgressView().controlSize(.large).padding(.bottom, 4) }
            Text(title).font(.headline)
            if let detail { Text(detail).font(.subheadline).foregroundStyle(.secondary) }
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .frame(maxWidth: 300)
        .background(.regularMaterial, in: .rect(cornerRadius: 20))
    }
}

private struct SessionToolbar: View {
    @Bindable var model: SessionModel
    @Binding var showsKeyboard: Bool
    @Binding var showsComposer: Bool
    @Binding var showsGuide: Bool
    let close: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button("연결 종료", systemImage: "xmark", action: close).padding(.horizontal, 6)
            Divider().frame(height: 24)
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    key("esc", name: "이스케이프", KeyCode.escape)
                    key("tab", name: "탭", KeyCode.tab)
                    modifier("⌘", name: "커맨드", .command)
                    modifier("⇧", name: "시프트", .shift)
                    modifier("⌥", name: "옵션", .option)
                    modifier("⌃", name: "컨트롤", .control)
                    key("←", name: "왼쪽 화살표", KeyCode.leftArrow)
                    key("↓", name: "아래쪽 화살표", KeyCode.downArrow)
                    key("↑", name: "위쪽 화살표", KeyCode.upArrow)
                    key("→", name: "오른쪽 화살표", KeyCode.rightArrow)
                }
                .padding(.horizontal, 8)
            }
            .scrollIndicators(.hidden)
            Divider().frame(height: 24)
            Button("화면 회전", systemImage: "rectangle.landscape.rotate", action: model.rotateScreen)
                .padding(.leading, 6)
            SessionMenu(model: model, showsComposer: $showsComposer, showsGuide: $showsGuide).padding(.leading, 6)
            Button(
                showsKeyboard ? "키보드 닫기" : "키보드 열기",
                systemImage: showsKeyboard ? "keyboard.chevron.compact.down" : "keyboard"
            ) { showsKeyboard.toggle() }
                .padding(.horizontal, 6)
        }
        .labelStyle(.iconOnly)
        .buttonStyle(KeyButtonStyle(isOn: false))
        .frame(height: 52)
        .background(.bar)
    }

    private func key(_ label: String, name: String, _ code: UInt16) -> some View {
        Button(label) { model.press(code) }.accessibilityLabel(name)
    }

    private func modifier(_ label: String, name: String, _ modifier: KeyModifiers) -> some View {
        let isOn = model.modifiers.contains(modifier)
        return Button(label) { model.modifiers.formSymmetricDifference(modifier) }
            .buttonStyle(KeyButtonStyle(isOn: isOn))
            .accessibilityLabel(name)
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// iOS drops a tap when the content of an open menu is replaced at that moment.
/// So this view must not read values that change without the user, such as the latency.
private struct SessionMenu: View {
    @Bindable var model: SessionModel
    @Binding var showsComposer: Bool
    @Binding var showsGuide: Bool

    var body: some View {
        Menu("더 보기", systemImage: "ellipsis") {
            Section {
                Button("문장 작성", systemImage: "square.and.pencil") { showsComposer = true }
                Button("맥에서 복사해 오기", systemImage: "arrow.down.doc") { model.copyFromMac() }
                Button("iPhone에서 붙여넣기", systemImage: "arrow.up.doc") { model.pasteFromPhone() }
            }
            Section("단축 동작") {
                Button("Spotlight", systemImage: "magnifyingglass") { model.shortcut(KeyCode.spotlight, []) }
                Button("Mission Control", systemImage: "rectangle.3.group") {
                    model.shortcut(KeyCode.missionControl, [])
                }
                Button("이전 앱으로 전환", systemImage: "arrow.left.arrow.right") {
                    model.shortcut(KeyCode.tab, .command)
                }
                Button("맥 화면 잠그기", systemImage: "lock") { model.shortcut(KeyCode.q, [.control, .command]) }
            }
            Section {
                Toggle("맥 소리 듣기", systemImage: "speaker.wave.2", isOn: $model.playsSound)
                Picker("조작 방식", systemImage: "hand.point.up.left", selection: $model.pointerMode) {
                    Text("트랙패드").tag(SessionModel.PointerMode.trackpad)
                    Text("직접 터치").tag(SessionModel.PointerMode.direct)
                }
                .pickerStyle(.menu)
                Button("조작 방법", systemImage: "questionmark.circle") { showsGuide = true }
            }
        }
        .menuOrder(.fixed)
    }
}

private struct KeyButtonStyle: ButtonStyle {
    let isOn: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(isOn ? .black : .white)
            .frame(minWidth: 44, minHeight: 40)
            .background(isOn ? AnyShapeStyle(.white) : AnyShapeStyle(.white.opacity(configuration.isPressed ? 0.3 : 0.12)),
                        in: .rect(cornerRadius: 9))
            .contentShape(.rect)
    }
}

private struct GestureGuide: View {
    let mode: SessionModel.PointerMode
    @Environment(\.dismiss) private var dismiss

    private var gestures: [(String, String, String)] {
        let isDirect = mode == .direct
        return [
            ("hand.point.up.left", "한 손가락으로 밀기", isDirect ? "스크롤" : "포인터 이동"),
            ("hand.tap", "한 번 탭", isDirect ? "그 자리를 클릭" : "클릭"),
            ("hand.tap.fill", "두 손가락으로 탭", "오른쪽 클릭"),
            ("hand.draw", "길게 누른 채 밀기", "드래그"),
            ("arrow.up.and.down", "두 손가락으로 밀기", isDirect ? "확대한 화면 이동" : "스크롤"),
            ("arrow.up.left.and.arrow.down.right", "두 손가락 벌리기", "확대"),
        ]
    }

    var body: some View {
        NavigationStack {
            List(gestures, id: \.1) { symbol, gesture, result in
                LabeledContent {
                    Text(result)
                } label: {
                    Label(gesture, systemImage: symbol)
                }
            }
            .navigationTitle(mode == .direct ? "화면을 직접 터치하세요" : "트랙패드처럼 사용하세요")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("확인") { dismiss() } }
        }
    }
}
