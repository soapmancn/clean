import Foundation

public enum UpdateCheckResult: Sendable, Equatable {
    case upToDate(current: String)
    case updateAvailable(latest: String, releaseURL: URL)
    case failed(message: String)
}

public enum UpdateChecker {
    public static let defaultRepo = "soapmancn/clean"

    private struct GitHubReleasePayload: Decodable {
        let tagName: String
        let htmlURL: String

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case htmlURL = "html_url"
        }
    }

    public static func currentVersion() -> String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.1.0"
    }

    public static func checkLatestRelease(
        repo: String = defaultRepo,
        currentVersion: String = currentVersion()
    ) async -> UpdateCheckResult {
        guard let url = URL(string: "https://api.github.com/repos/\(repo)/releases/latest") else {
            return .failed(message: "Invalid repository URL")
        }

        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Clean-macOS/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                return .failed(message: "HTTP \(http.statusCode)")
            }
            let payload = try JSONDecoder().decode(GitHubReleasePayload.self, from: data)
            let normalizedLatest = payload.tagName.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
            if compareSemver(normalizedLatest, isGreaterThan: currentVersion),
               let releaseURL = URL(string: payload.htmlURL) {
                return .updateAvailable(latest: normalizedLatest, releaseURL: releaseURL)
            }
            return .upToDate(current: currentVersion)
        } catch {
            return .failed(message: error.localizedDescription)
        }
    }

    /// Returns true if `lhs` is strictly newer than `rhs` (e.g. "1.2.0" > "1.1.0").
    public static func compareSemver(_ lhs: String, isGreaterThan rhs: String) -> Bool {
        let lParts = lhs.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
            .split(separator: ".")
            .map { Int($0) ?? 0 }
        let rParts = rhs.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
            .split(separator: ".")
            .map { Int($0) ?? 0 }
        let maxCount = max(lParts.count, rParts.count)
        for i in 0..<maxCount {
            let l = i < lParts.count ? lParts[i] : 0
            let r = i < rParts.count ? rParts[i] : 0
            if l != r {
                return l > r
            }
        }
        return false
    }
}
