import Foundation
import Darwin

// MARK: - Source resolution

public enum SourceTarget: Equatable {
    case github(repo: String)
    case gitURL(url: String)
    case local(URL)
    case unknown(String)
}

public enum SourceResolver {
    public static func resolve(_ input: String) -> SourceTarget {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .unknown("") }

        if trimmed.hasPrefix("/") || trimmed.hasPrefix("~") {
            let expanded = (trimmed as NSString).expandingTildeInPath
            return .local(URL(fileURLWithPath: expanded))
        }
        if trimmed.lowercased().hasPrefix("file://"), let url = URL(string: trimmed) {
            return .local(url)
        }
        if let comps = URLComponents(string: trimmed), let host = comps.host, !host.isEmpty {
            let hostLower = host.lowercased()
            let parts = comps.path.split(separator: "/").map(String.init)
            if hostLower == "github.com" || hostLower == "www.github.com" {
                guard parts.count >= 2 else { return .unknown(trimmed) }
                var name = parts[1]
                if name.hasSuffix(".git") { name = String(name.dropLast(4)) }
                return .github(repo: parts[0] + "/" + name)
            }
            return .gitURL(url: trimmed)
        }
        // "owner/repo" shorthand → GitHub
        let parts = trimmed.split(separator: "/")
        if parts.count == 2 && !trimmed.contains(" ") {
            var name = String(parts[1])
            if name.hasSuffix(".git") { name = String(name.dropLast(4)) }
            return .github(repo: String(parts[0]) + "/" + name)
        }
        return .unknown(trimmed)
    }
}

// MARK: - Source protocol

public struct SourceDelta {
    public var head: String
    public var commits: [GitHubCommit]
    public var files: [GitHubFileChange]
    public var firstRun: Bool
    public var note: String?

    public init(head: String, commits: [GitHubCommit], files: [GitHubFileChange], firstRun: Bool, note: String? = nil) {
        self.head = head
        self.commits = commits
        self.files = files
        self.firstRun = firstRun
        self.note = note
    }

    public var isEmpty: Bool { commits.isEmpty && files.isEmpty }
}

public protocol NotesSource {
    /// `previous` is the opaque checkpoint returned as `head` by the last run.
    func delta(previous: String?, lookbackDays: Int, now: Date) async throws -> SourceDelta
    func fileText(path: String) async throws -> String
}

public enum NotesSourceFactory {
    public static func make(config: AppConfig) throws -> NotesSource {
        let input = config.repo.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else {
            throw InspectorError.notConfigured("巡检资料位置未配置")
        }
        let branch = config.branch.trimmingCharacters(in: .whitespacesAndNewlines)
        switch SourceResolver.resolve(input) {
        case .github(let repo):
            let token = config.githubToken.trimmingCharacters(in: .whitespacesAndNewlines)
            return GitHubNotesSource(
                client: GitHubClient(),
                repo: repo,
                branch: branch.isEmpty ? "main" : branch,
                token: token.isEmpty ? nil : token
            )
        case .gitURL(let url):
            return GitMirrorNotesSource(
                url: url,
                branch: branch.isEmpty ? "main" : branch,
                mirrorRoot: AppPaths.mirrorsDir
            )
        case .local(let url):
            return LocalNotesSource(root: url)
        case .unknown(let s):
            throw InspectorError.notConfigured("无法识别的巡检资料位置：\(s)")
        }
    }
}

// MARK: - GitHub REST source

public struct GitHubNotesSource: NotesSource {
    public let client: GitHubClient
    public let repo: String
    public let branch: String
    public let token: String?

    public init(client: GitHubClient, repo: String, branch: String, token: String?) {
        self.client = client
        self.repo = repo
        self.branch = branch
        self.token = token
    }

    public func delta(previous: String?, lookbackDays: Int, now: Date) async throws -> SourceDelta {
        let head = try await client.headSHA(repo: repo, branch: branch, token: token)
        if let prev = previous, !prev.isEmpty {
            if prev == head {
                return SourceDelta(head: head, commits: [], files: [], firstRun: false)
            }
            do {
                let cmp = try await client.compare(repo: repo, base: prev, head: head, token: token)
                return SourceDelta(head: head, commits: cmp.commits, files: cmp.files, firstRun: false)
            } catch {
                // base 可能因 force-push 不存在，退化为首次巡检
                return try await firstRunDelta(head: head, now: now, lookbackDays: lookbackDays)
            }
        }
        return try await firstRunDelta(head: head, now: now, lookbackDays: lookbackDays)
    }

    private func firstRunDelta(head: String, now: Date, lookbackDays: Int) async throws -> SourceDelta {
        let since = now.addingTimeInterval(-Double(max(1, lookbackDays)) * 86400)
        var commits = (try? await client.commits(repo: repo, branch: branch, since: since, token: token)) ?? []
        var files: [GitHubFileChange] = []
        if let oldest = commits.last,
           let parents = try? await client.commitParents(repo: repo, sha: oldest.sha, token: token),
           let parent = parents.first,
           let cmp = try? await client.compare(repo: repo, base: parent, head: head, token: token) {
            files = cmp.files
            if commits.isEmpty { commits = cmp.commits }
        }
        return SourceDelta(head: head, commits: commits, files: files, firstRun: true)
    }

    public func fileText(path: String) async throws -> String {
        try await client.fileText(repo: repo, path: path, ref: branch, token: token)
    }
}

// MARK: - Local directory source

public struct LocalNotesSource: NotesSource {
    public let root: URL
    private static let iso = ISO8601DateFormatter()

    public init(root: URL) {
        self.root = root.standardizedFileURL
    }

    public func delta(previous: String?, lookbackDays: Int, now: Date) async throws -> SourceDelta {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: root.path, isDirectory: &isDir), isDir.boolValue else {
            throw InspectorError.notConfigured("本地笔记目录不存在：\(root.path)")
        }
        let firstRun = previous == nil
        let since: Date
        if let prev = previous, let parsed = Self.iso.date(from: prev) {
            since = parsed
        } else {
            since = now.addingTimeInterval(-Double(max(1, lookbackDays)) * 86400)
        }

        let skipDirs: Set<String> = [".git", ".obsidian", ".build", "node_modules", ".svn", ".hg", "Pods", "__pycache__"]
        var files: [GitHubFileChange] = []
        if let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) {
            for case let url as URL in enumerator {
                let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey])
                if values?.isDirectory == true {
                    if skipDirs.contains(url.lastPathComponent) {
                        enumerator.skipDescendants()
                    }
                    continue
                }
                guard InspectionContextBuilder.isTextPath(url.path) else { continue }
                guard let mtime = values?.contentModificationDate, mtime > since else { continue }
                let rel: String
                if url.path.hasPrefix(root.path + "/") {
                    rel = String(url.path.dropFirst(root.path.count + 1))
                } else {
                    rel = url.lastPathComponent
                }
                files.append(GitHubFileChange(filename: rel, additions: Self.lineCount(url: url), deletions: 0))
                if files.count >= 200 { break }
            }
        }
        files.sort { $0.filename < $1.filename }
        let note = "本地目录巡检：按文件修改时间筛选变更（无 git diff），每个文件计入的新增行数为它当前的总行数。"
        return SourceDelta(
            head: Self.iso.string(from: now),
            commits: [],
            files: files,
            firstRun: firstRun,
            note: note
        )
    }

    public func fileText(path: String) async throws -> String {
        let url = root.appendingPathComponent(path)
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            throw InspectorError.notConfigured("无法读取本地文件：\(path)")
        }
        return text
    }

    private static func lineCount(url: URL) -> Int {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return 0 }
        return text.isEmpty ? 0 : text.split(separator: "\n", omittingEmptySubsequences: false).count
    }
}

// MARK: - git CLI mirror source (CNB et al.)

struct GitProcessResult {
    let status: Int32
    let stdout: String
    let stderr: String
}

enum GitCLI {
    static func run(_ args: [String], timeout: TimeInterval = 120) throws -> GitProcessResult {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("bg-git-\(UUID().uuidString)")
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }
        let outURL = tmp.appendingPathComponent("out")
        let errURL = tmp.appendingPathComponent("err")
        fm.createFile(atPath: outURL.path, contents: nil)
        fm.createFile(atPath: errURL.path, contents: nil)
        let outHandle = try FileHandle(forWritingTo: outURL)
        let errHandle = try FileHandle(forWritingTo: errURL)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = args
        var env = ProcessInfo.processInfo.environment
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["GIT_HTTP_LOW_SPEED_LIMIT"] = "1000"
        env["GIT_HTTP_LOW_SPEED_TIME"] = "30"
        env["LC_ALL"] = "en_US.UTF-8"
        process.environment = env
        process.standardOutput = outHandle
        process.standardError = errHandle
        try process.run()

        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if process.isRunning {
            process.terminate()
            Thread.sleep(forTimeInterval: 0.3)
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
        process.waitUntilExit()
        try? outHandle.close()
        try? errHandle.close()
        let out = (try? String(contentsOf: outURL, encoding: .utf8)) ?? ""
        let err = (try? String(contentsOf: errURL, encoding: .utf8)) ?? ""
        return GitProcessResult(status: process.terminationStatus, stdout: out, stderr: err)
    }
}

public struct GitMirrorNotesSource: NotesSource {
    public let url: String
    public let branch: String
    public let mirrorDir: URL

    public init(url: String, branch: String, mirrorRoot: URL) {
        self.url = url
        self.branch = branch
        self.mirrorDir = mirrorRoot.appendingPathComponent(Self.stableKey(url), isDirectory: true)
    }

    static func stableKey(_ s: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in s.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return String(hash, radix: 16)
    }

    private func git(_ args: [String], timeout: TimeInterval = 60) throws -> String {
        let result = try GitCLI.run(["--git-dir", mirrorDir.path] + args, timeout: timeout)
        guard result.status == 0 else {
            let message = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            throw InspectorError.notConfigured("git 命令失败：\(message.isEmpty ? "status \(result.status)" : String(message.prefix(200)))")
        }
        return result.stdout
    }

    private func ensureMirror() throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: mirrorDir.appendingPathComponent("HEAD").path) {
            let result = try GitCLI.run(["--git-dir", mirrorDir.path, "fetch", "--prune", "--quiet", "origin"], timeout: 180)
            guard result.status == 0 else {
                let message = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                throw InspectorError.notConfigured("拉取仓库失败：\(message.isEmpty ? "status \(result.status)" : String(message.prefix(200)))")
            }
        } else {
            try fm.createDirectory(at: mirrorDir.deletingLastPathComponent(), withIntermediateDirectories: true)
            let result = try GitCLI.run(["clone", "--mirror", "--quiet", url, mirrorDir.path], timeout: 300)
            guard result.status == 0 else {
                try? fm.removeItem(at: mirrorDir)
                let message = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                throw InspectorError.notConfigured("无法克隆 \(url)：\(message.isEmpty ? "status \(result.status)" : String(message.prefix(200)))")
            }
        }
    }

    private func resolveHead() throws -> String {
        let requested = branch.trimmingCharacters(in: .whitespacesAndNewlines)
        if !requested.isEmpty {
            if let sha = try? git(["rev-parse", "--verify", "refs/heads/\(requested)^{commit}"]) {
                return sha.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if let sha = try? git(["rev-parse", "--verify", "refs/remotes/origin/\(requested)^{commit}"]) {
                return sha.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        if let sha = try? git(["rev-parse", "--verify", "HEAD^{commit}"]) {
            return sha.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        throw InspectorError.notConfigured("找不到分支或 HEAD：\(branch)")
    }

    private func parseLog(_ args: [String]) throws -> [GitHubCommit] {
        let out = try git(args)
        return out.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\u{1f}", maxSplits: 2).map(String.init)
            guard parts.count == 3 else { return nil }
            return GitHubCommit(sha: parts[0], message: parts[2], date: GitHubClient.parseISO(parts[1]))
        }
    }

    private func numstatFiles(base: String, head: String) throws -> [GitHubFileChange] {
        let out = try git(["diff", "--numstat", base, head])
        var files: [GitHubFileChange] = []
        for line in out.split(separator: "\n") {
            let parts = line.split(separator: "\t", maxSplits: 2).map(String.init)
            guard parts.count == 3 else { continue }
            files.append(GitHubFileChange(
                filename: parts[2],
                additions: Int(parts[0]) ?? 0,
                deletions: Int(parts[1]) ?? 0
            ))
        }
        return files
    }

    public func delta(previous: String?, lookbackDays: Int, now: Date) async throws -> SourceDelta {
        try ensureMirror()
        let head = try resolveHead()
        if let prev = previous, !prev.isEmpty {
            if prev == head {
                return SourceDelta(head: head, commits: [], files: [], firstRun: false)
            }
            if (try? git(["cat-file", "-e", "\(prev)^{commit}"])) != nil {
                let commits = try parseLog(["log", "--format=%H%x1f%aI%x1f%s", "-n", "200", "\(prev)..\(head)"])
                let files = try numstatFiles(base: prev, head: head)
                return SourceDelta(head: head, commits: commits, files: files, firstRun: false)
            }
            // checkpoint 失效（force-push 等）→ 退化为首次巡检
        }
        return try firstRunDelta(head: head, now: now, lookbackDays: lookbackDays)
    }

    private func firstRunDelta(head: String, now: Date, lookbackDays: Int) throws -> SourceDelta {
        let since = ISO8601DateFormatter().string(from: now.addingTimeInterval(-Double(max(1, lookbackDays)) * 86400))
        let commits = try parseLog(["log", "--format=%H%x1f%aI%x1f%s", "-n", "200", "--since=\(since)", head])
        var files: [GitHubFileChange] = []
        if let oldest = commits.last {
            let parentResult = try GitCLI.run(["--git-dir", mirrorDir.path, "rev-parse", "--verify", "\(oldest.sha)^"])
            var base: String?
            if parentResult.status == 0 {
                base = parentResult.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            } else if let emptyTree = try? git(["hash-object", "-t", "tree", "/dev/null"]) {
                // 根提交没有父提交：与空树比较得到全部文件
                base = emptyTree.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if let base {
                files = (try? numstatFiles(base: base, head: head)) ?? []
            }
        }
        return SourceDelta(head: head, commits: commits, files: files, firstRun: true)
    }

    public func fileText(path: String) async throws -> String {
        let head = try resolveHead()
        return try git(["show", "\(head):\(path)"])
    }
}
