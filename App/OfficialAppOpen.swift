import UIKit

enum OfficialAppOutcome {
    case written
    case unavailable(String)
    case notInstalled
    case profileFailed
    case concurrentUpdate
    case writeFailed
}

/// 禁止把携带 Bearer 的请求交给重定向目标。
private final class OfficialRedirectBlocker: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// 原生后台任务：只访问固定 BFF、固定官方偏好键；不在日志或回调中输出 token。
enum OfficialAppWorker {
    static func prepare(token: String) -> OfficialAppOutcome {
        guard OfficialAccountCodec.validToken(token) else { return .profileFailed }
        guard let response = profile(token: token) else {
            NSLog("[ACE-OfficialOpen] stage=profile_failed")
            return .profileFailed
        }
        let account: String
        do {
            account = try OfficialAccountCodec.fromHomeResponse(response, token: token)
        } catch {
            NSLog("[ACE-OfficialOpen] stage=profile_invalid")
            return .profileFailed
        }
        #if targetEnvironment(simulator)
        return .unavailable("simulator")
        #else
        let located: LocatedOfficialPreferences
        do {
            located = try OfficialFileAccess.locate()
        } catch OfficialFileAccessError.notInstalled {
            NSLog("[ACE-OfficialOpen] stage=app_missing")
            return .notInstalled
        } catch OfficialFileAccessError.unavailable(let stage) {
            return .unavailable(stage)
        } catch {
            NSLog("[ACE-OfficialOpen] stage=file_access_unavailable")
            return .unavailable("unknown")
        }
        defer { located.grants.forEach { ace_release_wq_grant($0) } }
        let target = located.url
        do {
            let original = try Data(contentsOf: target)
            guard original.count <= OfficialPreferences.maximumBytes else {
                NSLog("[ACE-OfficialOpen] stage=preferences_too_large")
                return .writeFailed
            }
            let replacement: Data
            do {
                replacement = try OfficialPreferences.replacingAccount(in: original, with: account)
            } catch {
                NSLog("[ACE-OfficialOpen] stage=payload_or_plist_invalid")
                return .profileFailed
            }
            do {
                try OfficialSessionWriter.write(replacement: replacement, over: original, at: target)
            } catch OfficialSessionWriteError.concurrentUpdate {
                NSLog("[ACE-OfficialOpen] stage=concurrent_update")
                return .concurrentUpdate
            } catch {
                NSLog("[ACE-OfficialOpen] stage=write_failed")
                return .writeFailed
            }
            let readback = try Data(contentsOf: target)
            try OfficialPreferences.verify(original: original, modified: readback, account: account)
            NSLog("[ACE-OfficialOpen] stage=written")
            return .written
        } catch {
            NSLog("[ACE-OfficialOpen] stage=verify_failed")
            return .writeFailed
        }
        #endif
    }

    /// 仅使用编译进应用的 HTTPS BFF，不跟随重定向，限制响应大小，不落盘 token。
    private static func profile(token: String) -> Data? {
        guard let url = URL(string: "https://tfamily.sdfj.org/member-v2/my/home") else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.httpBody = Data()
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 20
        let blocker = OfficialRedirectBlocker()
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        let session = URLSession(configuration: configuration, delegate: blocker, delegateQueue: queue)
        let finished = DispatchSemaphore(value: 0)
        var accepted: Data?
        let task = session.dataTask(with: request) { data, response, error in
            defer { finished.signal() }
            guard error == nil, let http = response as? HTTPURLResponse, http.statusCode == 200,
                  http.url == url, let data, data.count <= 262_144 else { return }
            accepted = data
        }
        task.resume()
        if finished.wait(timeout: .now() + 22) == .timedOut {
            task.cancel()
            session.invalidateAndCancel()
            return nil
        }
        session.finishTasksAndInvalidate()
        return accepted
    }
}

/// 网页只传一次性文档令牌与本次请求号；所有结果只回投到同一受信文档。
@MainActor final class OfficialAppOpenController: NSObject {
    private struct Request {
        let key: UUID
        let doc: String
        let id: String
        let token: String
    }

    private weak var shell: Shell?
    private var pending: Request?
    private var progress: UIAlertController?
    private var generation = 0

    init(shell: Shell) {
        self.shell = shell
        super.init()
    }

    /// 只支持公开 hotd0g 覆盖的系统范围；不满足时保持旧行为在 ACE 中打开。
    private static func supportsOfficialOpen() -> Bool {
        #if targetEnvironment(simulator)
        return false
        #else
        let value = ProcessInfo.processInfo.operatingSystemVersion
        let current = (value.majorVersion, value.minorVersion, value.patchVersion)
        return current >= (17, 0, 0) && current <= (27, 3, 0)
        #endif
    }

    func choose(key: UUID, doc: String, id: String, token: String) {
        guard pending == nil else {
            shell?.emit(key, doc, "tfamily:official-open-result", ["requestId": id, "status": "error", "message": "另一个账号正在打开，请稍后重试"])
            return
        }
        guard OfficialAccountCodec.validRequestId(id), OfficialAccountCodec.validToken(token) else {
            shell?.emit(key, doc, "tfamily:official-open-result", ["requestId": id, "status": "error", "message": "账号凭据无效，请重新打开"])
            return
        }
        guard Self.supportsOfficialOpen(), let shell, shell.presentedViewController == nil else {
            shell?.emit(key, doc, "tfamily:official-open-result", ["requestId": id, "status": "ace", "message": ""])
            return
        }
        let request = Request(key: key, doc: doc, id: id, token: token)
        pending = request
        generation += 1
        let sheet = UIAlertController(title: "打开 t-family", message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: "ACE高会助手内打开", style: .default) { [weak self] _ in
            self?.finish(request, status: "ace", message: "")
        })
        sheet.addAction(UIAlertAction(title: "官方 T-FAMILY 中打开", style: .default) { [weak self] _ in
            self?.confirmOfficial(request)
        })
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel) { [weak self] _ in
            self?.finish(request, status: "cancel", message: "已取消打开")
        })
        shell.present(sheet, animated: true)
    }

    private func confirmOfficial(_ request: Request) {
        guard pending?.id == request.id, self.shell != nil else { return }
        guard isCurrent(request) else {
            pending = nil
            return
        }
        let alert = UIAlertController(title: "切换到官方 T-FAMILY",
                                      message: "请先在多任务界面向上滑动，彻底关闭官方 T-FAMILY，再点“继续”。\n\n写入完成后将自动打开官方 App。",
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "取消", style: .cancel) { [weak self] _ in
            self?.finish(request, status: "cancel", message: "已取消打开")
        })
        alert.addAction(UIAlertAction(title: "继续", style: .default) { [weak self] _ in
            self?.start(request)
        })
        // 等前一个选择器的退场动画结束，避免已呈现控制器冲突。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.present(alert, request: request)
        }
    }

    private func present(_ alert: UIAlertController, request: Request, retries: Int = 20) {
        guard pending?.id == request.id, isCurrent(request), let shell else { return }
        guard shell.presentedViewController == nil else {
            if retries > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                    self?.present(alert, request: request, retries: retries - 1)
                }
            } else {
                finish(request, status: "error", message: "无法显示切换确认，请稍后重试")
            }
            return
        }
        shell.present(alert, animated: true)
    }

    private func start(_ request: Request) {
        guard pending?.id == request.id, isCurrent(request), self.shell != nil else { return }
        let waiting = UIAlertController(title: "正在打开官方 T-FAMILY", message: "正在校验账号资料并写入登录态，请稍候。", preferredStyle: .alert)
        progress = waiting
        present(waiting, request: request)
        let token = request.token
        DispatchQueue(label: "org.sdfj.ace.official-open", qos: .userInitiated).async { [weak self] in
            let outcome = OfficialAppWorker.prepare(token: token)
            DispatchQueue.main.async {
                self?.completed(request, outcome)
            }
        }
    }

    private func completed(_ request: Request, _ outcome: OfficialAppOutcome) {
        guard pending?.id == request.id else { return }
        let waiting = progress
        progress = nil
        guard let shell, let waiting, shell.presentedViewController === waiting else {
            handle(outcome, request)
            return
        }
        shell.dismiss(animated: true) { [weak self] in
            self?.handle(outcome, request)
        }
    }

    private func handle(_ outcome: OfficialAppOutcome, _ request: Request) {
        guard pending?.id == request.id else { return }
        switch outcome {
        case .written:
            guard let url = URL(string: "tfapp://") else {
                finish(request, status: "error", message: "登录态已写入，官方App启动失败，请手动打开")
                return
            }
            UIApplication.shared.open(url, options: [:]) { [weak self] opened in
                DispatchQueue.main.async {
                    if opened {
                        self?.finish(request, status: "official", message: "")
                    } else {
                        self?.finish(request, status: "error", message: "登录态已写入，官方App启动失败，请手动打开")
                    }
                }
            }
        case .unavailable(let stage):
            finish(request, status: "error", message: "官方模式当前不可用（\(stage)），未写入官方 App。请重试或改选 ACE 内打开")
        case .notInstalled:
            finish(request, status: "error", message: "请先安装已适配的官方 T-FAMILY 5.3.0")
        case .profileFailed:
            finish(request, status: "error", message: "账号资料校验失败，请返回数据组重新打开")
        case .concurrentUpdate:
            finish(request, status: "error", message: "官方 T-FAMILY 正在更新数据，请彻底关闭后重试")
        case .writeFailed:
            finish(request, status: "error", message: "官方 T-FAMILY 登录态写入失败，请稍后重试")
        }
    }

    private func isCurrent(_ request: Request) -> Bool {
        guard let shell, shell.focused == request.key, shell.docs[request.key] == request.doc,
              let page = shell.current, shell.pages[request.key] === page,
              page.url?.path == "/web/session-launch" else { return false }
        return true
    }

    /// 结果只携带请求号、状态和固定文案；token 永不返回网页或进入错误信息。
    private func finish(_ request: Request, status: String, message: String) {
        guard pending?.id == request.id, pending?.doc == request.doc else { return }
        pending = nil
        if let shell, let waiting = progress, shell.presentedViewController === waiting {
            progress = nil
            shell.dismiss(animated: true)
        }
        guard isCurrent(request) else { return }
        shell?.emit(request.key, request.doc, "tfamily:official-open-result", [
            "requestId": request.id, "status": status, "message": message,
        ])
    }
}
