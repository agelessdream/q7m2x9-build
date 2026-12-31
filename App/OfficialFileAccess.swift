import Darwin
import Foundation

/// 仅使用 hotd0g 的 PhotosFileProvider 授权，把访问范围固定到应用数据父目录。
/// 不接受网页传入路径；目标由容器元数据识别，偏好文件名固定。
enum OfficialFileAccess {
    static let containers = "/private/var/mobile/Containers/Data/Application"

    private static func readSmallFile(_ path: String, limit: Int) -> (Data?, Int32) {
        let fd = open(path, O_RDONLY)
        guard fd >= 0 else { return (nil, errno) }
        defer { close(fd) }
        var buffer = [UInt8](repeating: 0, count: limit)
        let count = buffer.withUnsafeMutableBytes { raw in
            Darwin.read(fd, raw.baseAddress, limit)
        }
        guard count >= 0 else { return (nil, errno) }
        return (Data(buffer.prefix(Int(count))), 0)
    }

    private static func grantContainers() throws -> Int64 {
        #if targetEnvironment(simulator)
        // 模拟器不加载设备专用 hotd0g，也不存在目标 App 容器。
        throw OfficialFileAccessError.unavailable("simulator")
        #else
        let handle = wq_hotdog_token(containers)
        guard handle >= 0 else { throw OfficialFileAccessError.unavailable("wq_grant_\(handle)") }
        return handle
        #endif
    }

    /// 每次从容器元数据定位，不硬编码安装 UUID；多个匹配或缺失均停止，避免写错 App。
    static func locate() throws -> LocatedOfficialPreferences {
        let containersGrant = try grantContainers()
        defer { ace_release_wq_grant(containersGrant) }
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: containers) else {
            throw OfficialFileAccessError.unavailable("container_list_failed")
        }
        var found: LocatedOfficialPreferences?
        let fm = FileManager.default
        for entry in entries.sorted() {
            let root = containers + "/" + entry
            var directory = stat()
            guard lstat(root, &directory) == 0, (directory.st_mode & S_IFMT) == S_IFDIR else { continue }
            let rootGrant = wq_hotdog_token(root)
            guard rootGrant >= 0 else { continue }
            let rootChildren = try? fm.contentsOfDirectory(atPath: root)
            ace_release_wq_grant(rootGrant)
            guard let rootChildren else { continue }
            guard rootChildren.contains("Library") else { continue }
            let library = root + "/Library"
            let libraryGrant = wq_hotdog_token(library)
            guard libraryGrant >= 0 else { continue }
            let libraryChildren = try? fm.contentsOfDirectory(atPath: library)
            ace_release_wq_grant(libraryGrant)
            guard let libraryChildren, libraryChildren.contains("Preferences") else { continue }
            let preferenceDirectory = library + "/Preferences"
            let directoryGrant = wq_hotdog_token(preferenceDirectory)
            guard directoryGrant >= 0 else { continue }
            let preferenceNames = try? fm.contentsOfDirectory(atPath: preferenceDirectory)
            guard let preferenceNames, preferenceNames.contains("com.sf.tf.plist") else {
                ace_release_wq_grant(directoryGrant)
                continue
            }
            let preferences = URL(fileURLWithPath: preferenceDirectory + "/com.sf.tf.plist")
            let fileGrant = wq_hotdog_token(preferences.path)
            guard fileGrant >= 0 else {
                ace_release_wq_grant(directoryGrant)
                continue
            }
            var info = stat()
            guard lstat(preferences.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
                  info.st_size > 0, Int(info.st_size) <= OfficialPreferences.maximumBytes else {
                ace_release_wq_grant(fileGrant)
                ace_release_wq_grant(directoryGrant)
                continue
            }
            guard found == nil else {
                // 两个有效数据容器时无法无歧义选择，不猜测。
                ace_release_wq_grant(fileGrant)
                ace_release_wq_grant(directoryGrant)
                throw OfficialFileAccessError.unavailable("multiple_containers")
            }
            found = LocatedOfficialPreferences(url: preferences, grants: [directoryGrant, fileGrant])
        }
        guard let found else { throw OfficialFileAccessError.unavailable("wq_access_failed") }
        return found
    }
}

struct LocatedOfficialPreferences {
    let url: URL
    let grants: [Int64]
}

enum OfficialFileAccessError: Error, Equatable {
    case unavailable(String)
    case notInstalled
}
