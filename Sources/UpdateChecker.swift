import Foundation

struct UpdateRelease {
    let version: String
    let tag: String
    let name: String
    let htmlURL: URL
    let downloadURL: URL?
    let notes: String
    let publishedAt: String?
}

enum UpdateCheckError: LocalizedError {
    case network(String)
    case badStatus(Int)
    case emptyRelease
    case invalidPayload
    case invalidURL

    var errorDescription: String? {
        switch self {
        case .network(let message):
            return localized("网络连接失败：%@", message)
        case .badStatus(let code):
            return localized("GitHub 返回了异常状态（HTTP %@）。", String(code))
        case .emptyRelease:
            return localized("GitHub 上暂时没有可用的发布版本。")
        case .invalidPayload:
            return localized("无法解析 GitHub 的版本信息。")
        case .invalidURL:
            return localized("发布地址无效。")
        }
    }
}

enum UpdateChecker {
    static let repository = "panda-star357/poement"
    static let repositoryURL = URL(string: "https://github.com/\(repository)")!
    static let installGuideURL = URL(string: "https://github.com/\(repository)/blob/main/docs/INSTALL.md")!
    static let releasesURL = URL(string: "https://github.com/\(repository)/releases/latest")!
    static let latestReleaseAPI = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!

    private struct GitHubRelease: Decodable {
        let tagName: String
        let name: String?
        let htmlURL: String
        let body: String?
        let publishedAt: String?
        let assets: [Asset]

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case name
            case htmlURL = "html_url"
            case body
            case publishedAt = "published_at"
            case assets
        }

        struct Asset: Decodable {
            let name: String
            let browserDownloadURL: String

            enum CodingKeys: String, CodingKey {
                case name
                case browserDownloadURL = "browser_download_url"
            }
        }
    }

    static func currentVersion() -> String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0.0.0"
    }

    static func fetchLatest(completion: @escaping (Result<UpdateRelease, Error>) -> Void) {
        var request = URLRequest(url: latestReleaseAPI)
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("Poement/\(currentVersion())", forHTTPHeaderField: "User-Agent")

        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 30
        configuration.httpAdditionalHeaders = ["Cache-Control": "no-cache"]
        let session = URLSession(configuration: configuration)

        session.dataTask(with: request) { data, response, error in
            if let error {
                completion(.failure(UpdateCheckError.network(error.localizedDescription)))
                return
            }
            guard let http = response as? HTTPURLResponse else {
                completion(.failure(UpdateCheckError.invalidPayload))
                return
            }
            guard http.statusCode == 200 else {
                completion(.failure(http.statusCode == 404 ? UpdateCheckError.emptyRelease : UpdateCheckError.badStatus(http.statusCode)))
                return
            }
            guard let data else {
                completion(.failure(UpdateCheckError.invalidPayload))
                return
            }
            do {
                let payload = try JSONDecoder().decode(GitHubRelease.self, from: data)
                guard let htmlURL = safeGitHubURL(payload.htmlURL) else {
                    completion(.failure(UpdateCheckError.invalidURL))
                    return
                }
                let version = normalizedVersion(payload.tagName)
                guard !version.isEmpty else {
                    completion(.failure(UpdateCheckError.invalidPayload))
                    return
                }
                let dmg = payload.assets.first { asset in
                    let lower = asset.name.lowercased()
                    return lower.hasSuffix(".dmg") && !lower.contains("sha256")
                }
                let download = dmg.flatMap { safeGitHubURL($0.browserDownloadURL) }
                completion(.success(UpdateRelease(
                    version: version,
                    tag: payload.tagName,
                    name: payload.name ?? payload.tagName,
                    htmlURL: htmlURL,
                    downloadURL: download,
                    notes: payload.body ?? "",
                    publishedAt: payload.publishedAt
                )))
            } catch {
                completion(.failure(UpdateCheckError.invalidPayload))
            }
        }.resume()
    }

    /// Compares dotted versions numerically. A release without a suffix is newer
    /// than the same number with a prerelease suffix (1.4.0 > 1.4.0-beta.1).
    static func isNewer(_ candidate: String, than current: String) -> Bool {
        compareVersions(candidate, current) == .orderedDescending
    }

    static func compareVersions(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let a = versionParts(lhs)
        let b = versionParts(rhs)
        let count = max(a.numbers.count, b.numbers.count)
        for index in 0..<count {
            let left = index < a.numbers.count ? a.numbers[index] : 0
            let right = index < b.numbers.count ? b.numbers[index] : 0
            if left != right {
                return left < right ? .orderedAscending : .orderedDescending
            }
        }
        switch (a.suffix, b.suffix) {
        case (nil, nil):
            return .orderedSame
        case (nil, _):
            return .orderedDescending
        case (_, nil):
            return .orderedAscending
        case (let left?, let right?):
            if left == right { return .orderedSame }
            return left.localizedStandardCompare(right) == .orderedAscending ? .orderedAscending : .orderedDescending
        }
    }

    static func normalizedVersion(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.lowercased().hasPrefix("v") {
            text.removeFirst()
        }
        return text
    }

    static func plainTextNotes(_ raw: String, limit: Int = 900) -> String {
        var text = raw
        text = text.replacingOccurrences(of: "\r\n", with: "\n")
        text = text.replacingOccurrences(of: "**", with: "")
        text = text.replacingOccurrences(of: "__", with: "")
        text = text.replacingOccurrences(of: "`", with: "")
        text = text.replacingOccurrences(of: #"\[([^\]]+)\]\([^\)]+\)"#, with: "$1", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?m)^#{1,6}\s*"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?m)^[-*]\s+"#, with: "• ", options: .regularExpression)
        let compact = text
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        if compact.count <= limit { return compact }
        let end = compact.index(compact.startIndex, offsetBy: limit)
        return String(compact[..<end]).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }

    private static func versionParts(_ raw: String) -> (numbers: [Int], suffix: String?) {
        let normalized = normalizedVersion(raw)
        let pieces = normalized.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let numbers = pieces[0].split(separator: ".").map { component -> Int in
            let digits = component.prefix { $0.isNumber }
            return Int(digits) ?? 0
        }
        let suffix = pieces.count > 1 && !pieces[1].isEmpty ? String(pieces[1]) : nil
        return (numbers, suffix)
    }

    private static func safeGitHubURL(_ raw: String) -> URL? {
        guard let url = URL(string: raw),
              url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(),
              host == "github.com" || host.hasSuffix(".github.com") || host == "objects.githubusercontent.com" else {
            return nil
        }
        return url
    }
}
