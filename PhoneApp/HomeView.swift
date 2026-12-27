import RemoteKit
import SwiftUI

struct HomeView: View {
    let store: MacStore
    @State private var openedMac: SavedMac?
    @State private var addsMac = false
    @State private var scanned: PairingInfo?
    /// Has the address of a saved Mac, but another key.
    @State private var replacement: PairingInfo?
    @State private var needsPasscode = false
    @State private var newVersion: AppVersion?
    @AppStorage("confirmsOwner") private var confirmsOwner = true

    var body: some View {
        NavigationStack {
            Group {
                if store.macs.isEmpty { emptyState } else { macList }
            }
            .navigationTitle("내 맥")
            .toolbar {
                if !store.macs.isEmpty {
                    Button("맥 추가", systemImage: "plus") { addsMac = true }
                }
            }
        }
        .sheet(isPresented: $addsMac, onDismiss: addScanned) {
            AddMacView { pairing in
                scanned = pairing
                addsMac = false
            }
        }
        .fullScreenCover(item: $openedMac) { mac in
            SessionView(mac: mac, store: store)
        }
        .task {
            guard let current = AppVersion(bundle: .main), let latest = try? await Release.latest().version else { return }
            if latest > current { newVersion = latest }
        }
        #if DEBUG
        // UI tests cannot scan a QR code.
        .onAppear {
            scanned = ProcessInfo.processInfo.environment["PAIRING_LINK"]
                .flatMap(URL.init(string:)).flatMap(PairingInfo.init(url:))
            addScanned()
        }
        #endif
        .alert("등록된 맥의 키를 바꿀까요?", isPresented: Binding(
            get: { replacement != nil }, set: { if !$0 { replacement = nil } }
        ), presenting: replacement) { pairing in
            Button("바꾸기") { confirmed("등록된 맥의 키를 바꿉니다.") { store.add(pairing) } }
            Button("취소", role: .cancel) {}
        } message: { pairing in
            Text("QR 코드의 키가 이미 등록된 맥(\(store.conflict(with: pairing)?.pairing.name ?? ""))의 키와 다릅니다. 그 맥에서 페어링을 초기화했을 때만 바꾸세요.")
        }
        .alert("iPhone 암호가 필요합니다", isPresented: $needsPasscode) {
        } message: {
            Text("다른 사람이 맥에 접속하지 못하도록 iPhone 설정에서 암호를 만든 뒤 다시 시도하세요.")
        }
    }

    private var macList: some View {
        List {
            Section {
                ForEach(store.macs) { mac in macRow(mac) }
            }
            Section {
                Toggle("접속할 때 Face ID 확인", isOn: Binding(get: { confirmsOwner }, set: setConfirmsOwner))
            } footer: {
                Text("Face ID를 쓸 수 없으면 iPhone 암호로 확인합니다.")
            }
            if let newVersion {
                Section {
                    Label("새 버전(\(newVersion.description))이 있습니다", systemImage: "arrow.down.circle")
                } footer: {
                    Text("Xcode가 있는 맥에서 최신 코드를 받아 설치 스크립트를 다시 실행하세요.")
                }
            }
        }
    }

    private func macRow(_ mac: SavedMac) -> some View {
        Button { open(mac) } label: {
            HStack(spacing: 14) {
                Image(systemName: "desktopcomputer")
                    .font(.title2)
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 48)
                    .background(.blue.gradient, in: .rect(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 3) {
                    Text(mac.pairing.name).font(.headline).foregroundStyle(.primary)
                    Text(mac.pairing.hosts.first ?? "").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.tertiary)
            }
            .padding(.vertical, 6)
        }
        .tint(.primary)
        .swipeActions {
            // Otherwise anyone holding the iPhone could put another Mac in its place.
            Button("삭제", systemImage: "trash") {
                confirmed("\(mac.pairing.name)의 등록을 지웁니다.") { store.remove(mac.id) }
            }
            .tint(.red)
        }
    }

    private func open(_ mac: SavedMac) {
        confirmed("\(mac.pairing.name)에 접속합니다.") { openedMac = mac }
    }

    private func addScanned() {
        guard let pairing = scanned else { return }
        scanned = nil
        guard store.conflict(with: pairing) == nil else { return replacement = pairing }
        confirmed("맥을 등록합니다.") { store.add(pairing) }
    }

    /// Turning the check off needs the owner as well. Otherwise anyone holding the iPhone could skip it.
    private func setConfirmsOwner(_ isOn: Bool) {
        guard !isOn else { return confirmsOwner = true }
        confirmed("접속할 때 확인하지 않도록 바꿉니다.") { confirmsOwner = false }
    }

    /// Continues after Face ID or the passcode, unless the user has turned the check off.
    private func confirmed(_ reason: String, _ action: @escaping () -> Void) {
        guard confirmsOwner else { return action() }
        guard OwnerCheck.isAvailable else { return needsPasscode = true }
        Task { if await OwnerCheck.confirm(reason) { action() } }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("연결된 맥이 없습니다", systemImage: "desktopcomputer")
        } description: {
            Text("맥에서 Remote Controller Host를 열고\n표시된 QR 코드를 스캔하세요.")
        } actions: {
            Button("맥 추가") { addsMac = true }.buttonStyle(.borderedProminent).controlSize(.large)
        }
    }
}
