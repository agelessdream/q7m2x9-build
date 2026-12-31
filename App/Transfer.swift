import UIKit
import WebKit
import CryptoKit
import Photos
import AVFoundation
import ImageIO

/// 公共媒体和更新清单不携带账号，不跟随重定向。
final class PublicRequest: NSObject, URLSessionTaskDelegate {
    /// 禁止服务器重定向到白名单以外的资源。
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    /// 只允许指定 MIME，按实际收到的字节数设限。
    static func read(_ url: URL, limit: Int, types: Set<String>) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = limit < 65536 ? 9 : 120
        let session = URLSession(configuration:config,delegate:PublicRequest(),delegateQueue:nil)
        defer { session.invalidateAndCancel() }
        let (bytes,raw) = try await session.bytes(from:url)
        guard let response = raw as? HTTPURLResponse, response.statusCode == 200,
              types.contains(response.mimeType ?? ""), response.expectedContentLength <= Int64(limit) else { throw URLError(.badServerResponse) }
        var data = Data()
        for try await byte in bytes {
            if data.count >= limit { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        if data.isEmpty { throw URLError(.zeroByteResource) }
        return data
    }
}

/// 仅参与系统文件选择和相册保存；不复制 Cookie 或访问用户已有照片。
@MainActor final class Transfer: NSObject, UIDocumentPickerDelegate {
    private weak var host: Shell?
    private var job: Origin?
    private var file: URL?
    private var saving = false
    private var clearing = false

    /// 只在原文档仍活动时发起系统交互。
    private func valid(_ owner: Shell, _ origin: Origin) -> Bool {
        owner.active && owner.focused == origin.tab && owner.docs[origin.tab] == origin.doc && owner.presentedViewController == nil
    }

    /// 临时目录专用，不使用业务文件名拼接目录。
    static var folder: URL { FileManager.default.temporaryDirectory.appendingPathComponent("ace-transfer",isDirectory:true) }

    /// 清理因系统回收中断的临时导出，不触及业务缓存。
    static func clean() {
        let fm = FileManager.default
        for url in (try? fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil)) ?? [] {
            if UUID(uuidString:url.deletingPathExtension().lastPathComponent) != nil { try? fm.removeItem(at:url) }
        }
    }

    /// 在用户选定目标前将文件保存在应用私有的临时目录。
    private func temp(_ ext: String) throws -> URL {
        try FileManager.default.createDirectory(at:Self.folder,withIntermediateDirectories:true)
        return Self.folder.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
    }

    /// 显式接收回调：部分 SDK 会把不带处理器的调用解析为 Void 重载。
    static func readChunk(_ web: WKWebView, _ args: [String:Any]) async throws -> [String:Any] {
        try await withCheckedThrowingContinuation { continuation in
            web.callAsyncJavaScript("return await window.aceChunk(key,id,path,mime,offset)",
                arguments:args,in:nil,in:.page,completionHandler:{ result in
                    switch result {
                    case .failure(let error): continuation.resume(throwing:error)
                    case .success(let raw):
                        guard let fields = raw as? [String:Any] else {
                            continuation.resume(throwing:URLError(.cannotDecodeContentData))
                            return
                        }
                        continuation.resume(returning:fields)
                    }
                })
        }
    }

    /// 由原文档同源下载，分块核对长度和 SHA-256 后才打开“存储到文件”。
    func export(_ owner: Shell, _ origin: Origin, _ path: String, _ kind: String, _ number: String) {
        guard job == nil, let web = owner.current, valid(owner,origin) else {
            owner.emit(origin.tab,origin.doc,"native-order-export-result",["requestId":origin.id,"status":"FAILED"])
            return
        }
        UserDefaults.standard.set(true,forKey:"exportUnfinished")
        job = origin
        host = owner
        Task {
            do {
                let mime = kind == "order" ? "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet" : "text/csv"
                // 业务编号已经过纯数字白名单校验；私有目录区分同名导出。
                let directory = Self.folder.appendingPathComponent(UUID().uuidString,isDirectory:true)
                try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
                let title = kind == "order" ? "订单" : (kind == "artist" ? "艺人任务" : "高会兑换")
                let dest = directory.appendingPathComponent(title + "-" + number).appendingPathExtension(kind == "order" ? "xlsx" : "csv")
                file = dest
                try Data().write(to:dest,options:.completeFileProtection)
                let handle = try FileHandle(forWritingTo:dest)
                defer { try? handle.close() }
                var offset = 0, total = 0
                var hash = SHA256(), expected = ""
                repeat {
                    guard valid(owner,origin) else { throw URLError(.cancelled) }
                    let obj = try await Self.readChunk(web,["key":origin.doc,"id":origin.id,"path":path,"mime":mime,"offset":offset])
                    guard let length = obj["size"] as? Int, (1...67108864).contains(length),
                          let digest = obj["hash"] as? String, digest.count == 64,
                          let text = obj["chunk"] as? String, text.count < 350000, let data = Data(base64Encoded:text),
                          data.count == min(262144,length-offset), !data.isEmpty else { throw URLError(.cannotDecodeContentData) }
                    if offset == 0 { total = length; expected = digest.lowercased() }
                    guard total == length else { throw URLError(.badServerResponse) }
                    hash.update(data:data)
                    try handle.write(contentsOf:data)
                    offset += data.count
                } while offset < total
                try handle.synchronize()
                let actual = hash.finalize().map { String(format:"%02x",$0) }.joined()
                guard valid(owner,origin), expected == actual else { throw URLError(.cannotDecodeRawData) }
                let picker = UIDocumentPickerViewController(forExporting:[dest],asCopy:true)
                picker.delegate = self
                picker.shouldShowFileExtensions = true
                owner.present(picker,animated:true)
            } catch { finish("FAILED") }
        }
    }

    /// 保存、系统取消、异常均有独立状态，原文档已销毁则丢弃通知。
    private func finish(_ status: String) {
        UserDefaults.standard.removeObject(forKey:"exportUnfinished")
        if let file { try? FileManager.default.removeItem(at:file.deletingLastPathComponent()) }
        if let job { host?.emit(job.tab,job.doc,"native-order-export-result",["requestId":job.id,"status":status]) }
        file = nil
        job = nil
        host = nil
    }

    /// 仅系统明确返回目标地址后才显示成功。
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        finish(urls.isEmpty ? "CANCELLED" : "SAVED")
    }

    /// 取消导出释放临时资源。
    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { finish("CANCELLED") }

    /// 保存公开 CDN 媒体；检查文件格式，图片尺寸、视频轨道及授权。
    func save(_ owner: Shell, _ origin: Origin, _ value: String, video: Bool) {
        let event = "native-bubble-image-result"
        guard !saving, valid(owner,origin), value.utf8.count < 8192, let url = URL(string:value),
              Site.https(url), url.host == "cos.tfent.cn", url.fragment == nil else {
            owner.emit(origin.tab,origin.doc,event,["requestId":origin.id,"ok":false,"message":"地址无效或正在保存"]); return
        }
        if video && ["webm","3gp","3gpp"].contains(url.pathExtension.lowercased()) {
            owner.emit(origin.tab,origin.doc,event,["requestId":origin.id,"ok":false,"message":"iOS 相册暂仅支持保存 MP4 视频"])
            return
        }
        saving = true
        Task {
            defer { saving = false }
            do {
                let bytes = try await PublicRequest.read(url,limit:(video ? 100 : 30)*1048576,
                    types:video ? ["video/mp4"] : ["image/png","image/jpeg","image/gif","image/webp"])
                let dest = try temp(video ? "mp4" : "image")
                defer { try? FileManager.default.removeItem(at:dest) }
                if video {
                    guard bytes.count > 12, bytes[4..<8] == Data("ftyp".utf8) else { throw URLError(.cannotDecodeContentData) }
                    try bytes.write(to:dest,options:.completeFileProtection)
                    let asset = AVURLAsset(url:dest)
                    let tracks = try await asset.loadTracks(withMediaType:.video)
                    let duration = try await asset.load(.duration)
                    guard !tracks.isEmpty, duration.seconds.isFinite, duration.seconds > 0 else { throw URLError(.cannotDecodeRawData) }
                } else {
                    guard let src = CGImageSourceCreateWithData(bytes as CFData,nil),
                          CGImageSourceGetStatus(src) == .statusComplete,
                          let info = CGImageSourceCopyPropertiesAtIndex(src,0,nil) as? [CFString:Any],
                          let width = info[kCGImagePropertyPixelWidth] as? Int,
                          let height = info[kCGImagePropertyPixelHeight] as? Int,
                          width > 0, height > 0, width <= 50000000 / height else { throw URLError(.cannotDecodeContentData) }
                }
                guard valid(owner,origin) else { throw URLError(.cancelled) }
                let auth = await PHPhotoLibrary.requestAuthorization(for:.addOnly)
                guard auth == .authorized || auth == .limited,
                      owner.docs[origin.tab] == origin.doc, owner.focused == origin.tab else { throw URLError(.noPermissionsToReadFile) }
                try await PHPhotoLibrary.shared().performChanges {
                    let request = PHAssetCreationRequest.forAsset()
                    if video { request.addResource(with:.video,fileURL:dest,options:nil) }
                    else { request.addResource(with:.photo,data:bytes,options:nil) }
                }
                owner.emit(origin.tab,origin.doc,event,["requestId":origin.id,"ok":true])
            } catch {
                owner.emit(origin.tab,origin.doc,event,["requestId":origin.id,"ok":false,"message":"保存失败，请检查媒体和相册权限"])
            }
        }
    }

    /// 仅统计本站 WebKit 资源缓存；不删除登录、历史、网页存储或离线业务数据。
    func cache(_ owner: Shell, _ origin: Origin, _ clear: Bool) {
        let event = "tfamily:media-cache"
        if clearing || saving || job != nil || (clear && owner.handoff.origin != nil) {
            owner.emit(origin.tab,origin.doc,event,["requestId":origin.id,"status":clearing ? "BUSY":"PROTECTED"]); return
        }
        clearing = true
        Task {
            defer { clearing = false }
            let store = WKWebsiteDataStore.default()
            let types: Set<String> = [WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache]
            let cache = URLCache.shared
            let before = cache.currentDiskUsage + cache.currentMemoryUsage
            if clear {
                await store.removeData(ofTypes:types,modifiedSince:.distantPast)
                cache.removeAllCachedResponses()
            }
            let size = cache.currentDiskUsage + cache.currentMemoryUsage
            owner.emit(origin.tab,origin.doc,event,["requestId":origin.id,"status":clear ? "CLEARED":"READ",
                "bytes":size,"releasedBytes":max(0,before-size),"partial":false])
        }
    }
}

extension Shell {
    /// 独立的 iOS 清单，只提供本地重签指引，不静默安装或下载 APK。
    func checkUpdate(_ origin: Origin?) {
        Task {
            var result = "未获取到 iOS 更新信息，请稍后重试或向分发者获取 IPA 重新签名安装"
            do {
                let url = URL(string:"https://static.sdfj.org/ios/ace-app-version.json")!
                let data = try await PublicRequest.read(url,limit:16384,types:["application/json"])
                let entry = try JSONDecoder().decode(ReleaseInfo.self,from:data)
                guard entry.valid else { throw URLError(.badServerResponse) }
                result = "已是最新版本"
                if entry.version.compare(version,options:.numeric) == .orderedDescending {
                    result = "有新版本 " + entry.version
                    if active && presentedViewController == nil && (origin == nil || (origin?.tab == focused && docs[focused] == origin?.doc)) {
                        let ui = UIAlertController(title:result,message:"下载后请在电脑使用原签名身份重新签名安装。\nSHA-256：\(entry.sha256)",preferredStyle:.alert)
                        ui.addAction(UIAlertAction(title:"稍后",style:.cancel))
                        ui.addAction(UIAlertAction(title:"下载 IPA",style:.default){ _ in UIApplication.shared.open(entry.url) })
                        present(ui,animated:true)
                    }
                }
            } catch { /* 错误只反馈给发起页面，不阻塞启动。 */ }
            if let origin { emit(origin.tab,origin.doc,"update",["requestId":origin.id,"message":result]) }
            else if presentedViewController == nil { note(result) }
        }
    }
}
