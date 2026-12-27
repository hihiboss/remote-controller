import Foundation
import Network
import Security

public enum SecureTransport {
    public static let keyLength = 32
    private static let identity = Data("remote-controller".utf8)

    public static func makeKey() -> Data {
        var bytes = [UInt8](repeating: 0, count: keyLength)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        precondition(status == errSecSuccess, "System random number generator failed")
        return Data(bytes)
    }

    /// Both sides prove that they hold `key` during the TLS handshake.
    /// ECDHE adds forward secrecy, so a key leaked later cannot decrypt recorded traffic.
    /// Network.framework supports pre-shared keys only up to TLS 1.2.
    public static func parameters(key: Data) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        sec_protocol_options_add_pre_shared_key(options, dispatchData(key), dispatchData(identity))
        sec_protocol_options_append_tls_ciphersuite(
            options,
            tls_ciphersuite_t(rawValue: UInt16(TLS_ECDHE_PSK_WITH_CHACHA20_POLY1305_SHA256))!
        )
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(options, .TLSv12)

        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 8
        return NWParameters(tls: tls, tcp: tcp)
    }

    private static func dispatchData(_ data: Data) -> __DispatchData {
        data.withUnsafeBytes { DispatchData(bytes: $0) } as __DispatchData
    }
}
