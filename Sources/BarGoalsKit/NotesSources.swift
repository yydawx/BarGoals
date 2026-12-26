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

        // SSH scp 写法：git@host:owner/repo.git
        if let colon = trimmed.firstIndex(of: ":"), trimmed[..<colon].contains("@"), !trimmed[..<colon].hasPrefix("/") {
            let userHost = String(trimmed[..<colon])
            let host = userHost.split(separator: "@").last.map(String.init) ?? ""
            let path = String(trimmed[trimmed.index(after: colon)...])
            let parts = path.split(separator: "/").map(String.init)
            if host.lowercased() == "github.com" || host.lowercased() == "www.github.com", parts.count >= 2 {
                return .github(repo: parts[0] + "/" + stripGitSuffix(parts[1]))
            }
            return .gitURL(url: trimmed)
        }

        if trimmed.hasPrefix("/") || trimmed.hasPrefix("~") {
            let expanded = (trimmed as NSString).expandingTildeInPath
            return .local(URL(fileURLWithPath: expanded))
        }
        if trimmed.hasPrefix("./") || trimmed.hasPrefix("../") {
            return .local(URL(fileURLWithPath: trimmed).standardizedFileURL)
        }
        if trimmed.lowercased().hasPrefix("file://"), let url = URL(string: trimmed) {
            return .local(url)
        }
        if let comps = URLComponents(string: trimmed), let host = comps.host, !host.isEmpty {
            let hostLower = host.lowercased()
            let parts = comps.path.split(separator: "/").map(String.init)
            if hostLower == "github.com" || hostLower == "www.github.com" {
                guard parts.count >= 2 else { return .unknown(trimmed) }
                return .github(repo: parts[0] + "/" + stripGitSuffix(parts[1]))
            }
            return .gitURL(url: trimmed)
        }
        // "owner/repo" shorthand → GitHub（严格限定仓库名合法字符，避免把带 ?/# 的串当仓库名）
        let parts = trimmed.split(separator: "/")
        if parts.count == 2, !trimmed.contains(" ") {
            let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_.-")
            if parts.allSatisfy({ !$0.isEmpty && String($0).unicodeScalars.allSatisfy(allowed.contains) }) {
                return .github(repo: String(parts[0]) + "/" + stripGitSuffix(String(parts[1])))
            }
        }
        return .unknown(trimmed)
    }

    private static func stripGitSuffix(_ s: String) -> String {
        s.hasSuffix(".git") ? String(s.dropLast(4)) : s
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

public protocol NotesSource: Sendable {
    /// `since` 是上一次巡检的时间；nil 表示首次巡检（回看 lookbackDays 天）。
    func delta(since: Date?, lookbackDays: Int, now: Date) async throws -> SourceDelta
    func fileText(path: String) async throws -> String
    func fileText(path: String, ref: String?) async throws -> String
}

public extension NotesSource {
    func fileText(path: String, ref: String?) async throws -> String {
        try await fileText(path: path)
    }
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

public struct GitHubNotesSource: NotesSource, Sendable {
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

    public func delta(since: Date?, lookbackDays: Int, now: Date) async throws -> SourceDelta {
        let head = try await client.headSHA(repo: repo, branch: branch, token: token)
        let cutoff = since ?? now.addingTimeInterval(-Double(max(1, lookbackDays)) * 86400)
        // 拉取失败必须抛错：吞成空数组会被误判“无变更”并推进检查点造成永久漏检
        let commits = try await client.commits(repo: repo, branch: branch, since: cutoff, token: token)
        var files: [GitHubFileChange] = []
        if let oldest = commits.last {
            let parents = try await client.commitParents(repo: repo, sha: oldest.sha, token: token)
            if let parent = parents.first {
                let cmp = try await client.compare(repo: repo, base: parent, head: head, token: token)
                files = cmp.files
            }
        }
        return SourceDelta(head: head, commits: commits, files: files, firstRun: false)
    }

    public func fileText(path: String) async throws -> String {
        try await client.fileText(repo: repo, path: path, ref: branch, token: token)
    }

    public func fileText(path: String, ref: String?) async throws -> String {
        try await client.fileText(repo: repo, path: path, ref: ref ?? branch, token: token)
    }
}

// MARK: - Local directory source

public struct LocalNotesSource: NotesSource, Sendable {
    public let root: URL

    public init(root: URL) {
        self.root = root.standardizedFileURL
    }

    public func delta(since: Date?, lookbackDays: Int, now: Date) async throws -> SourceDelta {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: root.path, isDirectory: &isDir), isDir.boolValue else {
            throw InspectorError.notConfigured("本地笔记目录不存在：\(root.path)")
        }
        let cutoff = since ?? now.addingTimeInterval(-Double(max(1, lookbackDays)) * 86400)
        let scanned = Self.collectChangedFiles(root: root, cutoff: cutoff)
        let files = scanned.files
        let limitNote = scanned.hitLimit ? "变更文件超过 200 个，已优先保留最近修改的 200 个。" : ""
        let note = "本地目录巡检：按文件修改时间筛选上次巡检以来变更的文件（首次为回看窗口；无 git diff，提交数恒为 0 不代表没有提交），每个文件计入的新增行数为它当前的总行数而非 diff 增删行。" + limitNote
        return SourceDelta(
            head: ISO8601DateFormatter().string(from: now),
            commits: [],
            files: files,
            firstRun: false,
            note: note
        )
    }

    public func fileText(path: String) async throws -> String {
        let url = root.appendingPathComponent(path)
        // 正文只用于截取前若干行片段，最多读取前 256KB 避免超大文件全量进内存
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            throw InspectorError.notConfigured("无法读取本地文件：\(path)")
        }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: 256 * 1024)) ?? Data()
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) else {
            throw InspectorError.notConfigured("无法读取本地文件（非文本编码）：\(path)")
        }
        return text
    }

    private static func collectChangedFiles(
        root: URL,
        cutoff: Date
    ) -> (files: [GitHubFileChange], hitLimit: Bool) {
        let fm = FileManager.default
        let skipDirs: Set<String> = [".git", ".obsidian", ".build", "node_modules", ".svn", ".hg", "Pods", "__pycache__"]
        var result: [(change: GitHubFileChange, mtime: Date)] = []
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return ([], false) }
        while let next = enumerator.nextObject() {
            guard let url = next as? URL else { continue }
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey])
            if values?.isDirectory == true {
                if skipDirs.contains(url.lastPathComponent) {
                    enumerator.skipDescendants()
                }
                continue
            }
            guard InspectionContextBuilder.isTextPath(url.path) else { continue }
            guard let mtime = values?.contentModificationDate, mtime > cutoff else { continue }
            let rel: String
            if url.path.hasPrefix(root.path + "/") {
                rel = String(url.path.dropFirst(root.path.count + 1))
            } else {
                rel = url.lastPathComponent
            }
            result.append((GitHubFileChange(filename: rel, additions: Self.lineCount(url: url), deletions: 0), mtime))
        }
        if result.count > 200 {
            result.sort { $0.mtime > $1.mtime }
            return (Array(result.prefix(200)).map(\.change), true)
        }
        return (result.map(\.change).sorted { $0.filename < $1.filename }, false)
    }

    private static func lineCount(url: URL) -> Int {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), !data.isEmpty else { return 0 }
        // 流式按字节数 \n，不为数行构造全量 Substring 数组
        var count = 0
        data.withUnsafeBytes { (buf: UnsafeRawBufferPointer) in
            for byte in buf where byte == 0x0A { count += 1 }
        }
        return count + 1
    }
}

// MARK: - git CLI mirror source (CNB et al.)

struct GitProcessResult {
    let status: Int32
    let stdout: String
    let stderr: String
}

enum GitCLI {
    private struct TimeoutError: Error {}

    private final class OnceBox: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        func runOnce(_ body: () -> Void) {
            lock.lock()
            defer { lock.unlock() }
            guard !done else { return }
            done = true
            body()
        }
    }

    /// 用 terminationHandler + continuation 异步等待 git 退出，不占用协作线程忙等；支持取消与超时终止。
    static func run(
        _ args: [String],
        timeout: TimeInterval = 120,
        executable: String = "/usr/bin/git"
    ) async throws -> GitProcessResult {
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
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = args
        var env = ProcessInfo.processInfo.environment
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["GIT_HTTP_LOW_SPEED_LIMIT"] = "1000"
        env["GIT_HTTP_LOW_SPEED_TIME"] = "30"
        env["GIT_SSH_COMMAND"] = "ssh -o BatchMode=yes"
        env["LC_ALL"] = "en_US.UTF-8"
        let currentPath = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        if !currentPath.contains("/opt/homebrew/bin") {
            env["PATH"] = currentPath + ":/opt/homebrew/bin:/usr/local/bin"
        }
        process.environment = env
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = outHandle
        process.standardError = errHandle

        let once = OnceBox()

        return try await withTaskCancellationHandler(operation: {
            try await withThrowingTaskGroup(of: GitProcessResult.self) { group in
                group.addTask {
                    try await withCheckedThrowingContinuation { (cont: CheckedContinuation<GitProcessResult, any Error>) in
                        process.terminationHandler = { proc in
                            once.runOnce {
                                try? outHandle.close()
                                try? errHandle.close()
                                let out = (try? String(contentsOf: outURL, encoding: .utf8)) ?? ""
                                let err = (try? String(contentsOf: errURL, encoding: .utf8)) ?? ""
                                cont.resume(returning: GitProcessResult(
                                    status: proc.terminationStatus,
                                    stdout: out,
                                    stderr: err
                                ))
                            }
                        }
                        do {
                            try process.run()
                        } catch {
                            once.runOnce {
                                try? outHandle.close()
                                try? errHandle.close()
                                cont.resume(throwing: error)
                            }
                        }
                    }
                }
                group.addTask {
                    try await Task.sleep(for: .seconds(timeout))
                    throw TimeoutError()
                }
                do {
                    guard let first = try await group.next() else { throw CancellationError() }
                    group.cancelAll()
                    return first
                } catch {
                    terminateTree(process)
                    group.cancelAll()
                    try? await group.waitForAll()
                    throw error
                }
            }
        }, onCancel: {
            terminateTree(process)
        })
    }

    private static func terminateTree(_ process: Process) {
        guard process.isRunning else { return }
        let pid = process.processIdentifier
        process.terminate()
        Task.detached {
            try? await Task.sleep(for: .milliseconds(500))
            if process.isRunning { kill(pid, SIGKILL) }
        }
    }
}

public struct GitMirrorNotesSource: NotesSource, Sendable {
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

    private func git(_ args: [String], timeout: TimeInterval = 60) async throws -> String {
        let result = try await GitCLI.run(["--git-dir", mirrorDir.path] + args, timeout: timeout)
        guard result.status == 0 else {
            let message = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            throw InspectorError.notConfigured("git 命令失败：\(message.isEmpty ? "status \(result.status)" : String(message.prefix(200)))")
        }
        return result.stdout
    }

    private var mirrorLockPath: String {
        mirrorDir.deletingLastPathComponent()
            .appendingPathComponent(mirrorDir.lastPathComponent + ".mirror.lock").path
    }

    private func ensureMirror() async throws {
        let fd = try await AsyncFileLock.acquire(forLockPath: mirrorLockPath)
        defer { AsyncFileLock.release(fd) }

        let fm = FileManager.default
        if fm.fileExists(atPath: mirrorDir.appendingPathComponent("HEAD").path) {
            var result = try await GitCLI.run(["--git-dir", mirrorDir.path, "fetch", "--prune", "--quiet", "origin"], timeout: 180)
            if result.status != 0, isLockError(result.stderr) {
                // 已持有本镜像的跨进程排他锁，残留 .lock 必是之前被中断的 fetch 留下的
                removeStaleGitLocks(in: mirrorDir)
                result = try await GitCLI.run(["--git-dir", mirrorDir.path, "fetch", "--prune", "--quiet", "origin"], timeout: 180)
            }
            guard result.status == 0 else {
                let message = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                throw InspectorError.notConfigured("拉取仓库失败：\(message.isEmpty ? "status \(result.status)" : String(message.prefix(200)))")
            }
        } else {
            try fm.createDirectory(at: mirrorDir.deletingLastPathComponent(), withIntermediateDirectories: true)
            // 先克隆到同级唯一临时目录，成功后原子移动；失败只清理自己的临时目录，绝不动共享目录
            let tmpClone = mirrorDir.deletingLastPathComponent()
                .appendingPathComponent("\(mirrorDir.lastPathComponent).clone-\(UUID().uuidString)", isDirectory: true)
            defer { try? fm.removeItem(at: tmpClone) }
            let result = try await GitCLI.run(["clone", "--mirror", "--quiet", url, tmpClone.path], timeout: 300)
            guard result.status == 0 else {
                let message = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                throw InspectorError.notConfigured("无法克隆 \(url)：\(message.isEmpty ? "status \(result.status)" : String(message.prefix(200)))")
            }
            if fm.fileExists(atPath: mirrorDir.path) {
                try fm.removeItem(at: mirrorDir)
            }
            try fm.moveItem(at: tmpClone, to: mirrorDir)
        }
    }

    private func isLockError(_ stderr: String) -> Bool {
        let s = stderr.lowercased()
        return s.contains(".lock") || s.contains("cannot lock ref")
    }

    private func removeStaleGitLocks(in dir: URL) {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: dir, includingPropertiesForKeys: nil) else { return }
        let urls = enumerator.allObjects.compactMap { $0 as? URL }
        for url in urls where url.lastPathComponent.hasSuffix(".lock") {
            try? fm.removeItem(at: url)
        }
    }

    private func resolveHead() async throws -> String {
        let requested = branch.trimmingCharacters(in: .whitespacesAndNewlines)
        if !requested.isEmpty {
            if let sha = try? await git(["rev-parse", "--verify", "refs/heads/\(requested)^{commit}"]) {
                return sha.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if let sha = try? await git(["rev-parse", "--verify", "refs/remotes/origin/\(requested)^{commit}"]) {
                return sha.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        if let sha = try? await git(["rev-parse", "--verify", "HEAD^{commit}"]) {
            return sha.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        throw InspectorError.notConfigured("找不到分支或 HEAD：\(branch)")
    }

    private func parseLog(_ args: [String]) async throws -> [GitHubCommit] {
        let out = try await git(args)
        return out.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\u{1f}", maxSplits: 2).map(String.init)
            guard parts.count == 3 else { return nil }
            return GitHubCommit(sha: parts[0], message: parts[2], date: GitHubClient.parseISO(parts[1]))
        }
    }

    private func numstatFiles(base: String, head: String) async throws -> [GitHubFileChange] {
        // -z 与 quotePath=false 避免中文路径被八进制转义；--no-renames 让每条记录固定为 add\tdel\tpath\0
        let out = try await git(["-c", "core.quotePath=false", "diff", "--numstat", "-z", "--no-renames", base, head])
        var files: [GitHubFileChange] = []
        for record in out.split(separator: "\0", omittingEmptySubsequences: true) {
            let parts = record.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 3 else { continue }
            let filename = parts[2].trimmingCharacters(in: .newlines)
            guard !filename.isEmpty else { continue }
            files.append(GitHubFileChange(
                filename: filename,
                additions: Int(parts[0].trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0,
                deletions: Int(parts[1].trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
            ))
        }
        return files
    }

    public func delta(since: Date?, lookbackDays: Int, now: Date) async throws -> SourceDelta {
        try await ensureMirror()
        let head = try await resolveHead()
        let cutoff = since ?? now.addingTimeInterval(-Double(max(1, lookbackDays)) * 86400)
        let sinceString = ISO8601DateFormatter().string(from: cutoff)
        let commits = try await parseLog(["log", "--format=%H%x1f%aI%x1f%s", "-n", "200", "--since=\(sinceString)", head])
        var files: [GitHubFileChange] = []
        if let oldest = commits.last {
            let parentResult = try await GitCLI.run(["--git-dir", mirrorDir.path, "rev-parse", "--verify", "\(oldest.sha)^"])
            var base: String?
            if parentResult.status == 0 {
                base = parentResult.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            } else if let emptyTree = try? await git(["hash-object", "-t", "tree", "/dev/null"]) {
                // 根提交没有父提交：与空树比较得到全部文件
                base = emptyTree.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if let base {
                files = try await numstatFiles(base: base, head: head)
            }
        }
        return SourceDelta(head: head, commits: commits, files: files, firstRun: false)
    }

    public func fileText(path: String) async throws -> String {
        try await fileText(path: path, ref: nil)
    }

    public func fileText(path: String, ref: String?) async throws -> String {
        let head: String
        if let ref, !ref.isEmpty {
            head = ref
        } else {
            head = try await resolveHead()
        }
        return try await git(["show", "\(head):\(path)"])
    }
}
