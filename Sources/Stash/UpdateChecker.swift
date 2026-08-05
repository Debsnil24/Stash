import Foundation
import Observation
import os

/// Asks GitHub whether a newer release exists.
///
/// This is the only outbound request Stash ever makes. It sends nothing but the HTTP
/// request itself — no identifiers, no history, no telemetry — and it can be switched
/// off in Settings › General. Sparkle would be the conventional answer, but it is a
/// third-party dependency and this project has none.
@MainActor
@Observable
final class UpdateChecker {
    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(version: String, url: URL)
        case failed(String)
    }

    static let releasesURL = URL(string: "https://github.com/Debsnil24/Stash/releases/latest")!
    private static let apiURL = URL(string: "https://api.github.com/repos/Debsnil24/Stash/releases/latest")!

    private let log = Logger(subsystem: "com.debsnil.stash", category: "updates")

    private(set) var state: State = .idle

    /// The version this build reports. `nil` outside an app bundle, which is why the
    /// check is disabled for `swift run` builds rather than comparing against nothing.
    static var currentVersion: String? {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }

    func check() async {
        guard let current = Self.currentVersion else {
            state = .failed("Update checking needs a built Stash.app.")
            return
        }

        state = .checking
        do {
            var request = URLRequest(url: Self.apiURL)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("Stash/\(current)", forHTTPHeaderField: "User-Agent")
            request.timeoutInterval = 15

            let (data, response) = try await URLSession.shared.data(for: request)

            if let http = response as? HTTPURLResponse, http.statusCode == 404 {
                // No releases published yet — not an error worth alarming anyone with.
                state = .upToDate
                return
            }
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                state = .failed("GitHub returned an unexpected response.")
                return
            }

            let release = try JSONDecoder().decode(Release.self, from: data)
            let latest = release.tagName.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))

            if Self.isNewer(latest, than: current) {
                state = .available(
                    version: latest,
                    url: URL(string: release.htmlURL) ?? Self.releasesURL
                )
            } else {
                state = .upToDate
            }
        } catch {
            log.error("Update check failed: \(error.localizedDescription)")
            state = .failed("Could not reach GitHub.")
        }
    }

    /// Numeric component-wise comparison, so 1.10.0 correctly beats 1.9.0 — which a
    /// string comparison would get backwards.
    static func isNewer(_ candidate: String, than current: String) -> Bool {
        func components(_ value: String) -> [Int] {
            value.split(separator: ".").map { Int($0.prefix(while: \.isNumber)) ?? 0 }
        }
        let a = components(candidate)
        let b = components(current)
        for index in 0..<max(a.count, b.count) {
            let left = index < a.count ? a[index] : 0
            let right = index < b.count ? b[index] : 0
            if left != right { return left > right }
        }
        return false
    }

    private struct Release: Decodable {
        let tagName: String
        let htmlURL: String

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case htmlURL = "html_url"
        }
    }
}
