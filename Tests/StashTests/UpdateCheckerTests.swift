import Foundation
import Testing
@testable import Stash

@MainActor
@Suite struct UpdateCheckerTests {
    @Test func comparesVersionsNumericallyNotAsStrings() {
        #expect(UpdateChecker.isNewer("1.10.0", than: "1.9.0"))
        #expect(UpdateChecker.isNewer("2.0.0", than: "1.99.99"))
        #expect(!UpdateChecker.isNewer("1.9.0", than: "1.10.0"))
    }

    @Test func sameVersionIsNotAnUpdate() {
        #expect(!UpdateChecker.isNewer("1.2.0", than: "1.2.0"))
    }

    @Test func trustsAnHTTPSGitHubReleasePage() {
        let page = "https://github.com/Debsnil24/Stash/releases/tag/v9.9.9"
        #expect(UpdateChecker.releasePageURL(page) == URL(string: page))
    }

    @Test(arguments: [
        "http://github.com/Debsnil24/Stash/releases/tag/v9.9.9",   // not https
        "https://evil.example/Stash.dmg",                          // wrong host
        "https://github.com.evil.example/releases",                // host suffix trick
        "https://api.github.com/repos/Debsnil24/Stash",            // subdomain
        "javascript:alert(1)",
        "",
    ])
    func replacesAnyOtherURLWithTheFixedReleasesPage(_ candidate: String) {
        #expect(UpdateChecker.releasePageURL(candidate) == UpdateChecker.releasesURL)
    }
}
