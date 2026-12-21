import Foundation

public struct GitHubCommit: Equatable {
    public var sha: String
    public var message: String
    public var date: Date?

    public init(sha: String, message: String, date: Date?) {
        self.sha = sha
        self.message = message
        self.date = date
    }
}

public struct GitHubFileChange: Equatable {
    public var filename: String
    public var additions: Int
    public var deletions: Int
    public var status: String?

    public init(filename: String, additions: Int, deletions: Int, status: String? = nil) {
        self.filename = filename
        self.additions = additions
        self.deletions = deletions
        self.status = status
    }
}

public struct GitHubCompareResult: Equatable {
    public var commits: [GitHubCommit]
    public var files: [GitHubFileChange]

    public init(commits: [GitHubCommit], files: [GitHubFileChange]) {
        self.commits = commits
        self.files = files
    }
}

public enum GitHubError: LocalizedError {
    case notConfigured(String)
    case badURL(String)
    case http(Int, String)
    case decoding(String)

    public var errorDescription: String? {
        switch self {
        case .notConfigured(let m): return "GitHub 未配置：\(m)"
        case .badURL(let s): return "GitHub 地址无效：\(s)"
        case .http(let code, let body): return "GitHub 请求失败（HTTP \(code)）：\(body.prefix(200))"
        case .decoding(let m): return "GitHub 响应解析失败：\(m)"
        }
    }
}

public protocol GitHubAPI {
    func headSHA(repo: String, branch: String, token: String?) async throws -> String
    func compare(repo: String, base: String, head: String, token: String?) async throws -> GitHubCompareResult
    func commits(repo: String, branch: String, since: Date, token: String?) async throws -> [GitHubCommit]
    func commitParents(repo: String, sha: String, token: String?) async throws -> [String]
    func fileText(repo: String, path: String, ref: String, token: String?) async throws -> String
}

public struct GitHubClient: GitHubAPI {
    private let session: URLSession

    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.timeoutIntervalForRequest = 30
            self.session = URLSession(configuration: cfg)
        }
    }

    private static func encodeComponent(_ s: String) -> String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    private func get(_ urlString: String, token: String?, accept: String = "application/vnd.github+json") async throws -> Data {
        guard let url = URL(string: urlString) else { throw GitHubError.badURL(urlString) }
        var req = URLRequest(url: url)
        req.setValue(accept, forHTTPHeaderField: "Accept")
        req.setValue("BarGoals", forHTTPHeaderField: "User-Agent")
        req.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        if let token, !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw GitHubError.decoding("无 HTTP 响应")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw GitHubError.http(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
        return data
    }

    public func headSHA(repo: String, branch: String, token: String?) async throws -> String {
        let data = try await get("https://api.github.com/repos/\(repo)/branches/\(Self.encodeComponent(branch))", token: token)
        struct Resp: Decodable { struct C: Decodable { var sha: String }; var commit: C? }
        guard let resp = try? JSONDecoder().decode(Resp.self, from: data), let sha = resp.commit?.sha else {
            throw GitHubError.decoding("branches 响应缺少 commit.sha")
        }
        return sha
    }

    public func compare(repo: String, base: String, head: String, token: String?) async throws -> GitHubCompareResult {
        let data = try await get("https://api.github.com/repos/\(repo)/compare/\(base)...\(head)", token: token)
        return try Self.parseCompare(data)
    }

    public func commits(repo: String, branch: String, since: Date, token: String?) async throws -> [GitHubCommit] {
        let iso = ISO8601DateFormatter().string(from: since)
        let url = "https://api.github.com/repos/\(repo)/commits?sha=\(Self.encodeComponent(branch))&since=\(Self.encodeComponent(iso))&per_page=100"
        let data = try await get(url, token: token)
        return try Self.parseCommits(data)
    }

    public func commitParents(repo: String, sha: String, token: String?) async throws -> [String] {
        let data = try await get("https://api.github.com/repos/\(repo)/commits/\(sha)", token: token)
        struct Resp: Decodable { struct P: Decodable { var sha: String }; var parents: [P]? }
        let resp = try JSONDecoder().decode(Resp.self, from: data)
        return (resp.parents ?? []).map(\.sha)
    }

    public func fileText(repo: String, path: String, ref: String, token: String?) async throws -> String {
        let encodedPath = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
        let url = "https://api.github.com/repos/\(repo)/contents/\(encodedPath)?ref=\(Self.encodeComponent(ref))"
        let data = try await get(url, token: token, accept: "application/vnd.github.raw")
        guard let text = String(data: data, encoding: .utf8) else {
            throw GitHubError.decoding("文件不是 UTF-8 文本：\(path)")
        }
        return text
    }

    // MARK: - Parsing

    private struct CompareDTO: Decodable {
        struct CommitDTO: Decodable {
            struct Inner: Decodable {
                struct Author: Decodable { var date: String? }
                var message: String?
                var author: Author?
            }
            var sha: String
            var commit: Inner?
        }
        struct FileDTO: Decodable {
            var filename: String
            var additions: Int?
            var deletions: Int?
            var status: String?
        }
        var commits: [CommitDTO]?
        var files: [FileDTO]?
    }

    private struct CommitListDTO: Decodable {
        struct Inner: Decodable {
            struct Author: Decodable { var date: String? }
            var message: String?
            var author: Author?
        }
        var sha: String
        var commit: Inner?
    }

    static func parseISO(_ string: String?) -> Date? {
        guard let string, !string.isEmpty else { return nil }
        let plain = ISO8601DateFormatter()
        if let d = plain.date(from: string) { return d }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: string)
    }

    public static func parseCompare(_ data: Data) throws -> GitHubCompareResult {
        let dto: CompareDTO
        do {
            dto = try JSONDecoder().decode(CompareDTO.self, from: data)
        } catch {
            throw GitHubError.decoding("compare: \(error)")
        }
        let commits = (dto.commits ?? []).map { c in
            GitHubCommit(
                sha: c.sha,
                message: (c.commit?.message ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                date: parseISO(c.commit?.author?.date)
            )
        }
        let files = (dto.files ?? []).map { f in
            GitHubFileChange(filename: f.filename, additions: f.additions ?? 0, deletions: f.deletions ?? 0, status: f.status)
        }
        return GitHubCompareResult(commits: commits, files: files)
    }

    public static func parseCommits(_ data: Data) throws -> [GitHubCommit] {
        let items: [CommitListDTO]
        do {
            items = try JSONDecoder().decode([CommitListDTO].self, from: data)
        } catch {
            throw GitHubError.decoding("commits: \(error)")
        }
        return items.map { item in
            GitHubCommit(
                sha: item.sha,
                message: (item.commit?.message ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                date: parseISO(item.commit?.author?.date)
            )
        }
    }
}
