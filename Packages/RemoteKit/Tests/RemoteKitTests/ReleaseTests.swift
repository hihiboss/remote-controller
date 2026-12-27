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

    /// Shortened answer of https://api.github.com/repos/OWNER/REPO/releases/latest
    @Test func readsGitHubAnswer() throws {
        let json = """
        {"tag_name": "v2.1.0", "name": "2.1.0", "draft": false, "assets": [
            {"name": "App.zip", "size": 3, "browser_download_url": "https://example.com/v2.1.0/App.zip"}
        ]}
        """
        #expect(try Release(json: Data(json.utf8)).version == AppVersion("2.1.0"))
        #expect(throws: (any Error).self) { try Release(json: Data(#"{"tag_name": "nightly", "assets": []}"#.utf8)) }
        #expect(throws: (any Error).self) { try Release(json: Data(#"{"message": "Not Found"}"#.utf8)) }
    }
}
