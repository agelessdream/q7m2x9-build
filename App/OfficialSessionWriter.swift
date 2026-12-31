import Darwin
import Foundation

/// 对 T-FAMILY 容器内的单个偏好文件做可回滚的原子替换；不建立磁盘旧账号备份。
enum OfficialSessionWriter {
    static let maximumBytes = 8_000_000

    /// expected 是本次读取并完成变换的原字节；替换前再次读取，发现并发变化立即放弃。
    static func write(replacement: Data, over expected: Data, at target: URL) throws {
        try replace(target: target, expected: expected, replacement: replacement)
        guard let readback = try? Data(contentsOf: target), readback == replacement else {
            // 仅在目标仍能确认是本次写入内容时回滚，绝不用旧状态覆盖第三方的新修改。
            _ = try? replace(target: target, expected: replacement, replacement: expected)
            throw OfficialSessionWriteError.verificationFailed
        }
    }

    private static func replace(target: URL, expected: Data, replacement: Data) throws {
        let path = target.path
        guard expected.count <= maximumBytes, replacement.count <= maximumBytes else {
            throw OfficialSessionWriteError.tooLarge
        }
        var info = stat()
        guard lstat(path, &info) == 0 else { throw OfficialSessionWriteError.io(errno) }
        guard (info.st_mode & S_IFMT) == S_IFREG, info.st_size >= 0, Int(info.st_size) <= maximumBytes else {
            throw OfficialSessionWriteError.invalidTarget
        }
        guard (try? Data(contentsOf: target)) == expected else {
            throw OfficialSessionWriteError.concurrentUpdate
        }
        let temporary = target.deletingLastPathComponent().appendingPathComponent(".ace-session-\(UUID().uuidString).tmp")
        let tempPath = temporary.path
        var fd = tempPath.withCString { Darwin.open($0, O_WRONLY | O_CREAT | O_EXCL, info.st_mode & 0o777) }
        guard fd >= 0 else { throw OfficialSessionWriteError.io(errno) }
        var closed = false
        defer {
            if fd >= 0 { close(fd) }
            if !closed { _ = tempPath.withCString { unlink($0) } }
        }
        _ = fchmod(fd, info.st_mode & 0o777)
        try replacement.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard let base = raw.baseAddress else { return }
            var written = 0
            while written < raw.count {
                let count = Darwin.write(fd, base.advanced(by: written), raw.count - written)
                if count < 0 {
                    if errno == EINTR { continue }
                    throw OfficialSessionWriteError.io(errno)
                }
                guard count > 0 else { throw OfficialSessionWriteError.io(EIO) }
                written += count
            }
        }
        guard fsync(fd) == 0 else { throw OfficialSessionWriteError.io(errno) }
        guard close(fd) == 0 else { fd = -1; throw OfficialSessionWriteError.io(errno) }
        fd = -1
        // 官方 App/cfprefsd 若在变换期间写入，原文件摘要会变化；此时保留对方版本。
        guard (try? Data(contentsOf: target)) == expected else {
            throw OfficialSessionWriteError.concurrentUpdate
        }
        guard tempPath.withCString({ source in path.withCString { rename(source, $0) } }) == 0 else {
            throw OfficialSessionWriteError.io(errno)
        }
        closed = true
    }
}

enum OfficialSessionWriteError: Error, Equatable {
    case invalidTarget
    case tooLarge
    case concurrentUpdate
    case verificationFailed
    case io(Int32)
}
