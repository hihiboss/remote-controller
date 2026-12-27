import Foundation
import Observation
import RemoteKit
import Security

struct SavedMac: Codable, Identifiable, Equatable {
    var id = UUID()
    var pairing: PairingInfo
}

/// Paired Macs. The whole list lives in the keychain because it contains the keys.
@MainActor @Observable
final class MacStore {
    private(set) var macs: [SavedMac] = []

    private static let query: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword,
        kSecAttrService: "com.junhuikim.remotecontroller",
        kSecAttrAccount: "macs",
    ]

    init() {
        var result: CFTypeRef?
        let query = Self.query.merging([kSecReturnData: true]) { $1 }
        if SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data {
            macs = (try? JSONDecoder().decode([SavedMac].self, from: data)) ?? []
        }
    }

    /// A saved Mac that `add` would give another key. Another Mac could use this to take its place.
    func conflict(with pairing: PairingInfo) -> SavedMac? {
        macs.first { !Set($0.pairing.hosts).isDisjoint(with: pairing.hosts) && $0.pairing.key != pairing.key }
    }

    /// Scanning the same Mac again updates it.
    func add(_ pairing: PairingInfo) {
        if let index = macs.firstIndex(where: { !Set($0.pairing.hosts).isDisjoint(with: pairing.hosts) }) {
            macs[index].pairing = pairing
        } else {
            macs.append(SavedMac(pairing: pairing))
        }
        save()
    }

    func update(_ id: SavedMac.ID, name: String, hosts: [String]) {
        guard let index = macs.firstIndex(where: { $0.id == id }),
              PairingInfo.accepts(name: name, hosts: hosts)
        else { return }
        var mac = macs[index]
        mac.pairing.name = name
        mac.pairing.hosts = hosts
        guard mac != macs[index] else { return }
        macs[index] = mac
        save()
    }

    func remove(_ id: SavedMac.ID) {
        macs.removeAll { $0.id == id }
        save()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(macs) else { return }
        let attributes: [CFString: Any] = [
            kSecValueData: data,
            kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        if SecItemUpdate(Self.query as CFDictionary, attributes as CFDictionary) == errSecItemNotFound {
            SecItemAdd(Self.query.merging(attributes) { $1 } as CFDictionary, nil)
        }
    }
}
