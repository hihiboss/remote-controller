import RemoteKit
import SwiftUI

struct HomeView: View {
    let store: MacStore
    @State private var openedMac: SavedMac?
    @State private var addsMac = false
    @State private var linkedPairing: PairingInfo?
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
        .sheet(isPresented: $addsMac) {
            AddMacView { pairing in
                store.add(pairing)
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
        // Any website can open a link, so a linked Mac is added only after the user agrees.
        .onOpenURL { linkedPairing = PairingInfo(url: $0) }
        .alert("이 맥을 추가할까요?", isPresented: Binding(
            get: { linkedPairing != nil }, set: { if !$0 { linkedPairing = nil } }
        ), presenting: linkedPairing) { pairing in
            Button("추가") { store.add(pairing) }
            Button("취소", role: .cancel) {}
        } message: { pairing in
            Text("\(pairing.name)\n\(pairing.hosts.joined(separator: ", "))\n\n직접 만든 연결 링크일 때만 추가하세요.")
        }
    }

    private var macList: some View {
        List {
            Section {
                ForEach(store.macs) { mac in macRow(mac) }
            }
            if OwnerCheck.isAvailable {
                Section {
                    Toggle("접속할 때 Face ID 확인", isOn: Binding(get: { confirmsOwner }, set: setConfirmsOwner))
                } footer: {
                    Text("Face ID를 쓸 수 없으면 iPhone 암호로 확인합니다.")
                }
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
            Button("삭제", systemImage: "trash", role: .destructive) { store.remove(mac.id) }
        }
    }

    private func open(_ mac: SavedMac) {
        guard confirmsOwner, OwnerCheck.isAvailable else { return openedMac = mac }
        Task {
            if await OwnerCheck.confirm("\(mac.pairing.name)에 접속합니다.") { openedMac = mac }
        }
    }

    /// Turning the check off needs the owner as well. Otherwise anyone holding the iPhone could skip it.
    private func setConfirmsOwner(_ isOn: Bool) {
        guard !isOn else { return confirmsOwner = true }
        Task {
            if await OwnerCheck.confirm("접속할 때 확인하지 않도록 바꿉니다.") { confirmsOwner = false }
        }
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
