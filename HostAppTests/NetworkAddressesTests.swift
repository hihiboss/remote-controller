import Network
import XCTest

final class NetworkAddressesTests: XCTestCase {
    func testConnectionsFromThisMacAreRecognized() throws {
        let addresses = Host.current().addresses.filter { IPv4Address($0) != nil }
        XCTAssertTrue(addresses.contains("127.0.0.1"))
        for address in addresses + ["127.0.0.2"] { XCTAssertFalse(isOtherDevice(address), address) }
    }

    func testOtherDevicesAreAccepted() {
        // Reserved for examples, so no Mac has them.
        for address in ["192.0.2.1", "198.51.100.7", "203.0.113.9"] { XCTAssertTrue(isOtherDevice(address), address) }
    }

    func testUnknownEndpointsAreRefused() {
        XCTAssertFalse(isOtherDevice("::1"))
        XCTAssertFalse(isOtherDevice("2001:db8::1"))
        XCTAssertFalse(NetworkAddresses.isOtherDevice(.unix(path: "/tmp/socket")))
    }

    private func isOtherDevice(_ address: String) -> Bool {
        NetworkAddresses.isOtherDevice(.hostPort(host: NWEndpoint.Host(address), port: 47800))
    }
}
