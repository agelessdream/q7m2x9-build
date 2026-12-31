import UIKit
import WebKit
import UserNotifications

/// 配置会被 window.open 子页共享；不能在这里强引用控制器或缓存当前页。
@MainActor final class Receiver: NSObject, WKScriptMessageHandler {
    weak var owner: Shell?
    /// 每一条消息都按真实来源 WebView 重新路由。
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        owner?.receive(message)
    }
}

extension Shell: WKNavigationDelegate, WKUIDelegate {
    /// 子页必须使用 WebKit 提供的配置；共享平台 Cookie，业务身份留在各标签。
    func makePage(_ supplied: WKWebViewConfiguration?) -> WKWebView {
        let config = supplied ?? WKWebViewConfiguration()
        if supplied == nil {
            config.applicationNameForUserAgent = "ACEiOS/" + version
            config.allowsInlineMediaPlayback = true
            config.preferences.javaScriptCanOpenWindowsAutomatically = true
            let handler = Receiver()
            handler.owner = self
            let bridge = Bundle.main.url(forResource:"Bridge",withExtension:"js")!
            config.userContentController.add(handler,name:"ace")
            config.userContentController.addUserScript(WKUserScript(source:try! String(contentsOf:bridge,encoding:.utf8),injectionTime:.atDocumentStart,forMainFrameOnly:true))
        }
        let web = WKWebView(frame:.zero,configuration:config)
        web.uiDelegate = self
        web.navigationDelegate = self
        web.allowsBackForwardNavigationGestures = false
        web.scrollView.contentInsetAdjustmentBehavior = .never
        return web
    }

    /// 只认已登记的标签实例。
    func tab(_ page: WKWebView) -> UUID? {
        pages.first { $0.value === page }?.key
    }

    /// 原生回调与发起文档绑定，参数经 WebKit 结构化传递。
    func emit(_ key: UUID, _ doc: String, _ event: String, _ value: [String:Any]) {
        guard let page = pages[key], docs[key] == doc, Site.bridge(page.url) else { return }
        page.callAsyncJavaScript("window.aceReceive?.(key,event,value)",arguments:["key":doc,"event":event,"value":value],in:nil,in:.page,completionHandler:nil)
    }

    /// 导航切换时撤销旧文档权限，文档加载后重新发起握手。
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        guard let id = tab(webView), navigationByTab[id] === navigation else { return }
        docs[id] = nil
        names[id] = nil
        failures.remove(id)
        if Site.bridge(webView.url) { webView.evaluateJavaScript("window.aceReady?.()",completionHandler:nil) }
        paint()
    }

    /// 只有当前可见标签消耗首屏等待时间；恢复时重新观察而非重新请求。
    func reconcilePaint() {
        for key in Array(paintDeadlines.keys) where !active || key != focused {
            paintDeadlines.removeValue(forKey:key)?.cancel()
        }
        let key = focused
        guard active, waitingForPaint.contains(key), paintDeadlines[key] == nil else { return }
        let deadline = DispatchWorkItem { [weak self] in
            guard let self, self.active, self.focused == key, self.waitingForPaint.contains(key) else { return }
            self.finishPaint(key)
            self.failures.insert(key)
            self.paint()
        }
        paintDeadlines[key] = deadline
        DispatchQueue.main.asyncAfter(deadline:.now()+20,execute:deadline)
    }

    /// 页面可见、确定失败或关闭时注销同一标签的计时。
    func finishPaint(_ key: UUID) {
        waitingForPaint.remove(key)
        paintDeadlines.removeValue(forKey:key)?.cancel()
    }

    /// 绑定本次导航，避免旧请求在新页面上显示失败。
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        if let id = tab(webView) {
            edgeColors[id] = nil
            navigationByTab[id] = navigation
            finishPaint(id)
            failures.remove(id)
            waitingForPaint.insert(id)
            reconcilePaint()
        }
        paint()
    }

    /// 记录已完成导航的安全入口。
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let key = tab(webView), navigationByTab[key] === navigation else { return }
        navigationByTab[key] = nil
        if Site.bridge(webView.url) { webView.evaluateJavaScript("window.aceReady?.()",completionHandler:nil) }
        if !Site.bridge(webView.url) {
            finishPaint(key)
            failures.remove(key)
        }
        persist()
        paint()
        #if DEBUG && targetEnvironment(simulator)
        smoke(webView)
        #endif
    }

    /// 用用户确认的安全重试代替自动重放。
    func failed(_ web: WKWebView, _ error: Error?) {
        guard let id = tab(web) else { return }
        // 只有旧页面仍可交互时才忽略取消；冷启动空白页必须能手动重试。
        if let e = error as NSError?,
           (e.domain == NSURLErrorDomain && e.code == NSURLErrorCancelled) ||
           (e.domain == "WebKitErrorDomain" && e.code == 102) {
            if docs[id] != nil && web.url != nil { paint(); return }
        }
        navigationByTab[id] = nil
        finishPaint(id)
        failures.insert(id)
        docs[id] = nil
        names[id] = nil
        paint()
    }

    /// 迟到的失败和旧文档取消不覆盖新导航；仍展示旧文档时不弹超时。
    private func endNavigation(_ web: WKWebView, _ navigation: WKNavigation?, _ error: Error) {
        guard let key = tab(web), navigationByTab[key] === navigation else { return }
        navigationByTab[key] = nil
        finishPaint(key)
        failed(web,error)
    }

    /// 传输失败。
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { endNavigation(webView,navigation,error) }
    /// DNS、离线或 TLS 失败使用相同的重试入口。
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { endNavigation(webView,navigation,error) }
    /// 仅自动重建一次前台只读入口。保留其他标签，禁止重放查询、支付交接或 POST。
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard let key = tab(webView) else { return }
        docs[key] = nil
        names[key] = nil
        guard webView === current, active, handoff.origin == nil, !prefs.bool(forKey:"unverified"),
              let url = webView.url, Site.bridge(url), url.query == nil, url.fragment == nil,
              Site.bookmark(url,fixed:tabs.selected == 0) == url,
              rebuilt.insert(key).inserted else { failed(webView,nil); return }
        tabs.items[tabs.selected].url = url
        if tabs.items[tabs.selected].offset != nil { restorePosition.insert(key) }
        openEntry(webView)
    }

    /// 允许受信站点开独立窗口，保留先开空白页再跳转邮箱的行为。
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard webView === current, active, navigationAction.sourceFrame.isMainFrame,
              Site.bridge(webView.url), let url = navigationAction.request.url,
              Site.allowed(url) || url.absoluteString == "about:blank" else { return nil }
        guard tabs.append(url) else { note("标签已满，请先关闭一个标签。"); return nil }
        return select(tabs.selected,popup:configuration)
    }

    /// 固定页即便收到 window.close 也保留。
    func webViewDidClose(_ webView: WKWebView) {
        if let key = tab(webView), let i = tabs.items.firstIndex(where:{$0.id == key}) { close(i) }
    }

    /// 只在前台主文档允许外部应用跳转，外站不继承桥权限。
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { decisionHandler(.cancel); return }
        if Site.mailBodyFrame(url, page:webView.url, mainFrame:action.targetFrame?.isMainFrame) {
            decisionHandler(.allow)
            return
        }
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--fixture") {
            decisionHandler(url.absoluteString == "about:blank" || url == Site.home ? .allow : .cancel)
            return
        }
        #endif
        if action.targetFrame == nil && (url.absoluteString == "about:blank" || Site.allowed(url)) &&
            !(webView.url?.path.hasPrefix("/sjz") == true || url.path == "/web/session-launch") {
            decisionHandler(.cancel)
            if webView === current && action.sourceFrame.isMainFrame && Site.allowed(url) && tabs.append(url) {
                select(tabs.selected,entry:url)
            }
            return
        }
        if url.absoluteString == "about:blank" || Site.allowed(url) { decisionHandler(.allow); return }
        decisionHandler(.cancel)
        guard active, webView === current, action.sourceFrame.isMainFrame,
              action.targetFrame?.isMainFrame != false, let pageURL = webView.url, Site.allowed(pageURL) else { return }
        if url.scheme == "alipays" || url.scheme == "weixin" {
            let sender = action.sourceFrame.securityOrigin
            guard Site.payment(url), Site.bridge(webView.url), sender.protocol == "https",
                  sender.host == Site.home.host, sender.port == 0 || sender.port == 443,
                  let doc = docs[focused] else { note("支付入口未通过核对，请回到原订单检查状态。"); return }
            let source = Origin(tab:focused,doc:doc,id:UUID().uuidString)
            if url.scheme == "alipays" {
                guard let order = Site.alipayOrder(url) else { note("支付宝订单参数无效，请先核对订单。"); return }
                payAlipay(order,source)
            } else { launch(url,source) }
        } else if action.navigationType == .linkActivated && Site.https(url) {
            UIApplication.shared.open(url)
        }
    }

    /// 支付宝只走 SDK，不向系统重放网页的 Scheme；若手动切回，由 foreground 消费一次。
    func payAlipay(_ order: String, _ source: Origin) {
        guard active, source.tab == focused, docs[focused] == source.doc, Site.validOrder(order),
              presentedViewController == nil, let window = view.window, handoff.begin(source) else { return }
        #if targetEnvironment(simulator)
        rejected(source)
        #else
        prefs.set(true,forKey:"unverified")
        let accepted = ACEPayOrder(order,Site.alipayCallback,window) { [weak self] in
            DispatchQueue.main.async {
                guard let self, self.active, self.handoff.origin == source else { return }
                self.handoff.cancel(source)
                guard self.focused == source.tab, self.docs[source.tab] == source.doc else { return }
                // SDK 内置收银台可能不切后台，主动触发一次原网页的只读核验。
                self.emit(source.tab,source.doc,"activity",["active":false,"hidden":self.bubble.isHidden])
                self.sync()
            }
        }
        if !accepted { rejected(source); return }
        // 钱包没有真正跳出且没有 SDK 内嵌收银台时，解除本地锁，绝不重发。
        DispatchQueue.main.asyncAfter(deadline:.now()+12) { [weak self] in
            guard let self, self.active, self.handoff.origin == source, self.presentedViewController == nil,
                  self.view.window?.isKeyWindow == true else { return }
            self.rejected(source)
        }
        #endif
    }

    /// 微信维持原有交接，只触发一次；未安装或系统拒绝时回到原页复核。
    func launch(_ url: URL, _ source: Origin) {
        guard url.scheme == "weixin", handoff.begin(source) else { return }
        guard UIApplication.shared.canOpenURL(url) else { rejected(source); return }
        prefs.set(true,forKey:"unverified")
        UIApplication.shared.open(url,options:[:]) { [weak self] opened in
            guard let self, self.handoff.origin == source else { return }
            if !opened { self.rejected(source); return }
            // 外部应用未真正带走焦点时清除交接锁，不重新唤起。
            DispatchQueue.main.asyncAfter(deadline:.now()+4) { [weak self] in
                guard let self, self.active, self.handoff.origin == source else { return }
                self.rejected(source)
            }
        }
    }

    /// 无法跳转也不能把外部请求视为付款成功或失败。
    private func rejected(_ origin: Origin) {
        handoff.cancel(origin)
        guard docs[origin.tab] == origin.doc, origin.tab == focused else { return }
        note("未能确认支付应用已打开。请检查是否安装，并核对原订单状态。")
        emit(origin.tab,origin.doc,"activity",["active":false,"hidden":bubble.isHidden])
        sync()
    }

    /// 扫码权限只交给受信站内扫码入口和系统授权面板。
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        let ok = active && webView === current && frame.isMainFrame && type == .camera
            && origin.protocol == "https" && origin.host == Site.home.host && Site.bridge(webView.url)
            && webView.url?.path == "/web/mine/bindings/scan"
        decisionHandler(ok ? .prompt : .deny)
    }

    /// 校验来源、文档和活动状态；不同标签的回调不可互相消费。
    func receive(_ message: WKScriptMessage) {
        let sender = message.frameInfo.securityOrigin
        guard message.frameInfo.isMainFrame, sender.protocol == "https", sender.host == Site.home.host,
              sender.port == 0 || sender.port == 443, let web = message.webView, let key = tab(web),
              Site.bridge(web.url), let body = message.body as? [String:Any],
              let doc = body["doc"] as? String, UUID(uuidString:doc) != nil,
              let action = body["action"] as? String, let id = body["id"] as? String, id.utf8.count < 128 else { return }
        if action == "ready" {
            guard docs[key] == nil || docs[key] == doc else { return }
            docs[key] = doc
            emit(key,doc,"activity",["active":active && key == focused,"hidden":bubble.isHidden])
            return
        }
        guard docs[key] == doc else { return }
        if action == "officialOpen" {
            guard key == focused, active, let nonce = body["nonce"] as? String, nonce == doc,
                  web.url?.path == "/web/session-launch", let token = body["token"] as? String else { return }
            officialOpen.choose(key:key, doc:doc, id:id, token:token)
            return
        }
        let value = body["value"] as? String ?? ""
        if action == "painted" {
            guard navigationByTab[key] == nil || web.url == message.frameInfo.request.url else { return }
            finishPaint(key)
            failures.remove(key)
            if restorePosition.remove(key) != nil, let item = tabs.items.first(where:{$0.id == key}),
               item.url == web.url, let offset = item.offset, Site.bridge(web.url) {
                emit(key,doc,"position",["y":offset,"path":item.url.path])
            }
            paint()
            return
        }
        if action == "draftClear" { drafts.clear(key); return }
        if action == "draftSave" || action == "draftRead" {
            guard let scope = body["scope"] as? String, BubbleDrafts.valid(scope,web.url),
                  UUID(uuidString:id) != nil else { return }
            if action == "draftSave" {
                guard body["value"] is String, (active && key == focused) || value.isEmpty else { return }
                drafts.save(key,scope,value)
            } else if active && key == focused {
                emit(key,doc,"tfamily:bubble-draft-result",["id":id,"text":drafts.read(key,scope)])
            }
            return
        }
        if action == "label" { names[key] = value.isEmpty ? nil : String(value.filter{!$0.isNewline}.prefix(30)); return }
        if action == "settings" {
            Task {
                let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
                #if DEBUG
                let debug = true
                #else
                let debug = false
                #endif
                emit(key,doc,"tfamily:app-settings",["requestId":id,"version":version,"debug":debug,"notificationsEnabled":status == .authorized || status == .provisional])
            }
            return
        }
        guard key == focused, active else { return }
        let origin = Origin(tab:key,doc:doc,id:id)
        switch action {
        case "close":
            guard let index = tabs.items.firstIndex(where: { $0.id == key }) else { return }
            close(index)
        case "state": sync()
        case "show": reveal()
        case "toggle": toggleBubble()
        case "position":
            // 只保存白名单只读地址对应的整数位置，禁止写入表单和查询正文。
            guard let url = web.url, url == Site.bookmark(url,fixed:tabs.selected == 0),
                  let y = Int(value), (0...1000000).contains(y) else { return }
            tabs.items[tabs.selected].url = url
            tabs.items[tabs.selected].offset = y > 0 ? y : nil
            persist()
        case "color":
            let bytes = value.split(separator:",").compactMap { UInt8($0) }
            guard bytes.count == 6 else { return }
            func rgb(_ index:Int) -> UIColor {
                UIColor(red:CGFloat(bytes[index])/255,green:CGFloat(bytes[index+1])/255,blue:CGFloat(bytes[index+2])/255,alpha:1)
            }
            edgeColors[key] = (rgb(0),rgb(3))
            paint()
        case "notification":
            if let url = URL(string:UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
        case "cache": transfer.cache(self,origin,body["value"] as? Bool == true)
        case "update": checkUpdate(origin)
        case "order","artist","vip":
            guard Site.groupPage(web.url), let path = Site.exportPath(action,value) else {
                emit(key,doc,"native-order-export-result",["requestId":id,"status":"FAILED"])
                return
            }
            transfer.export(self,origin,path,action,value)
        case "image","video":
            guard Site.familyPage(web.url) else {
                emit(key,doc,"native-bubble-image-result",["requestId":id,"ok":false,"message":"请在原媒体页保存"])
                return
            }
            transfer.save(self,origin,value,video:action == "video")
        default: break
        }
    }

    /// 非活动标签不抢占用户正在操作的窗口。
    private func dialog(_ web: WKWebView, _ frame: WKFrameInfo, _ text: String,
                        prompt: String?, cancel: Bool, done: @escaping (String?) -> Void) {
        guard active, web === current, frame.isMainFrame, let url = web.url, Site.allowed(url),
              presentedViewController == nil else { done(nil); return }
        let alert = UIAlertController(title:url.host,message:String(text.prefix(500)),preferredStyle:.alert)
        if let prompt { alert.addTextField { $0.text = prompt } }
        if cancel { alert.addAction(UIAlertAction(title:"取消",style:.cancel){ _ in done(nil) }) }
        alert.addAction(UIAlertAction(title:"确定",style:.default){ [weak alert] _ in done(alert?.textFields?.first?.text ?? "") })
        present(alert,animated:true)
    }

    /// 兼容网页提示框。
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        dialog(webView,frame,message,prompt:nil,cancel:false){ _ in completionHandler() }
    }
    /// 兼容网页确认框。
    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        dialog(webView,frame,message,prompt:nil,cancel:true){ completionHandler($0 != nil) }
    }
    /// 兼容网页输入框。
    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        dialog(webView,frame,prompt,prompt:defaultText ?? "",cancel:true,done:completionHandler)
    }
}
