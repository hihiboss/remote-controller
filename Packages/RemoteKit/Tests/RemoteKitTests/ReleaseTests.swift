import Foundation
import Testing
@testable import RemoteKit

@Suite struct ReleaseTests {
    @Test func readsVersions() throws {
        #expect(try #require(AppVersion("2.10.3")).description == "2.10.3")
        #expect(AppVersion("v2.10.3") == AppVersion("2.10.3"))
    }

    @Test(arguments: ["", "2", "2.1", "2.1.0.1", "2.1.0-beta", "v2.-1.0", "2.1.x", "2.1.0\n", "99999999999999999999.0.0"])
    func rejectsOtherText(_ text: String) {
        #expect(AppVersion(text) == nil)
    }

    @Test func comparesNumbersInsteadOfText() throws {
        let sorted = try ["2.0.0", "2.0.9", "2.0.10", "2.1.0", "10.0.0"].map { try #require(AppVersion($0)) }
        #expect(sorted.shuffled().sorted() == sorted)
    }

    @Test func readsTheReleasePage() throws {
        let release = try Release(page: URL(string: "https://github.com/OWNER/REPO/releases/tag/v2.1.0")!)
        #expect(release.version == AppVersion("2.1.0"))
        #expect(release.folder.absoluteString == "https://github.com/OWNER/REPO/releases/download/v2.1.0")
    }

    /// GitHub shows the list when there is no release, and its login page when the repository is private.
    @Test(arguments: ["https://github.com/OWNER/REPO/releases", "https://github.com/login", "https://github.com"])
    func rejectsOtherPages(_ page: String) {
        #expect(throws: (any Error).self) { try Release(page: URL(string: page)!) }
    }
}
