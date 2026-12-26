import Darwin
import Foundation

/// 跨进程排他文件锁。锁文件固定为 `<path>.lock` 且不删除，避免替换锁文件导致 inode 变化后锁失效。
enum CrossProcessLock {
    static func withLock<T>(for url: URL, _ body: () throws -> T) rethrows -> T {
        let fd = openLockFile(for: url)
        guard fd >= 0 else { return try body() }
        defer {
            flock(fd, LOCK_UN)
            close(fd)
        }
        guard flock(fd, LOCK_EX) == 0 else { return try body() }
        return try body()
    }

    private static func openLockFile(for url: URL) -> Int32 {
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        return open(url.path + ".lock", O_CREAT | O_RDWR, 0o600)
    }
}

/// 异步非阻塞获取的跨进程文件锁（用于持锁跨越 `await` 的 git 镜像操作，不阻塞协作线程池）。
enum AsyncFileLock {
    static func acquire(forLockPath lockPath: String) async throws -> Int32 {
        let dir = URL(fileURLWithPath: lockPath).deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        while true {
            try Task.checkCancellation()
            let fd = open(lockPath, O_CREAT | O_RDWR, 0o600)
            guard fd >= 0 else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }
            if flock(fd, LOCK_EX | LOCK_NB) == 0 {
                return fd
            }
            close(fd)
            try await Task.sleep(for: .milliseconds(200))
        }
    }

    static func release(_ fd: Int32) {
        flock(fd, LOCK_UN)
        close(fd)
    }
}
