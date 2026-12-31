import UIKit
import WebKit

@main final class App: UIResponder, UIApplicationDelegate {}

/// 单窗口，后台遮罩避免系统任务卡片暴露账号和订单。
final class Scene: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private let root = Shell()
    private let cover = UIView()

    /// 在系统提供的窗口场景里建立唯一的页面容器。
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene:scene)
        window.rootViewController = root
        self.window = window
        window.makeKeyAndVisible()
        handle(options.urlContexts)
    }

    /// 场景尚存时接收钱包回跳；原标签只按活动状态查询原订单。
    func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
        handle(contexts)
    }

    /// 无在途支付的陌生回跳直接忽略；冷恢复不重新发起支付。
    private func handle(_ contexts: Set<UIOpenURLContext>) {
        #if !targetEnvironment(simulator)
        if root.handoff.origin != nil || root.prefs.bool(forKey:"unverified"),
           let url = contexts.map({$0.url}).first(where:Site.isCallback) { ACEPayReturn(url) }
        #endif
    }

    /// 仅以系统前台事件通知原网页核验，不信任任何外部回调参数。
    func sceneDidBecomeActive(_ scene: UIScene) {
        cover.removeFromSuperview()
        root.foreground(true)
    }

    /// 在切换应用前保存安全入口并冻结活动事件。
    func sceneWillResignActive(_ scene: UIScene) {
        root.foreground(false)
        guard let window else { return }
        cover.backgroundColor = .systemBackground
        cover.frame = window.bounds
        cover.autoresizingMask = [.flexibleWidth,.flexibleHeight]
        window.addSubview(cover)
    }
}

@MainActor final class Shell: UIViewController, UIGestureRecognizerDelegate {
    let prefs = UserDefaults.standard
    var tabs = Tabs.restore(UserDefaults.standard.data(forKey:"tabs.v1"))
    var pages: [UUID:WKWebView] = [:]
    var names: [UUID:String] = [:]
    var docs: [UUID:String] = [:]
    var failures = Set<UUID>()
    var rebuilt = Set<UUID>()
    var paintDeadlines = [UUID:DispatchWorkItem]()
    var waitingForPaint = Set<UUID>()
    var navigationByTab = [UUID:WKNavigation]()
    let drafts = BubbleDrafts()
    var active = false
    var handoff = Handoff()
    let transfer = Transfer()
    lazy var officialOpen = OfficialAppOpenController(shell:self)
    let bubble = UIButton(type:.custom)
    private let restoreButton = UIButton(type:.system)
    private lazy var recover = UITapGestureRecognizer(target:self,action:#selector(reveal))
    private lazy var edge = UIPanGestureRecognizer(target:self,action:#selector(edgeBack(_:)))
    private weak var edgeSource: WKWebView?
    private var edgeDocument: String?
    private let content = UIView()
    private let retry = UIButton(type:.system)
    private let spinner = UIActivityIndicatorView(style:.large)
    private let launch = UILabel()
    private let lowerEdge = UIView()
    var edgeColors: [UUID:(UIColor,UIColor)] = [:]
    var restorePosition = Set<UUID>()
    private var shielded = false
    private var checkExport = UserDefaults.standard.bool(forKey:"exportUnfinished")
    var focused: UUID { tabs.items[tabs.selected].id }
    var current: WKWebView? { pages[focused] }
    var version: String { Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "1.0.0" }
    override var preferredStatusBarStyle: UIStatusBarStyle { view.backgroundColor?.isDark == true ? .lightContent : .darkContent }

    /// 所有页面使用相同的安全区约束；恢复时仅创建当前标签。
    override func viewDidLoad() {
        super.viewDidLoad()
        Transfer.clean()
        drafts.prune(Set(tabs.items.map(\.id)))
        view.backgroundColor = .systemBackground
        lowerEdge.isUserInteractionEnabled = false
        view.addSubview(lowerEdge)
        view.addSubview(content)
        content.translatesAutoresizingMaskIntoConstraints = false
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([content.topAnchor.constraint(equalTo:safe.topAnchor),
            content.bottomAnchor.constraint(equalTo:view.keyboardLayoutGuide.topAnchor), content.leadingAnchor.constraint(equalTo:safe.leadingAnchor),
            content.trailingAnchor.constraint(equalTo:safe.trailingAnchor)])
        bubble.bounds.size = CGSize(width:54,height:54)
        bubble.backgroundColor = UIColor(white:0.19,alpha:0.78)
        bubble.tintColor = .white
        bubble.setImage(UIImage(systemName:"square.grid.2x2.fill",withConfiguration:UIImage.SymbolConfiguration(pointSize:23)),for:.normal)
        bubble.layer.cornerRadius = 27
        bubble.layer.shadowOpacity = 0.18
        bubble.layer.shadowRadius = 7
        bubble.layer.shadowOffset = CGSize(width:0,height:3)
        bubble.titleLabel?.font = .boldSystemFont(ofSize:15)
        bubble.accessibilityLabel = "标签和常用操作"
        bubble.isHidden = prefs.bool(forKey:"hidden")
        bubble.addTarget(self,action:#selector(menu),for:.touchUpInside)
        bubble.addGestureRecognizer(UIPanGestureRecognizer(target:self,action:#selector(drag(_:))))
        restoreButton.setImage(UIImage(systemName:"square.on.square"),for:.normal)
        restoreButton.accessibilityLabel = "恢复悬浮按钮"
        restoreButton.addTarget(self,action:#selector(reveal),for:.touchUpInside)
        restoreButton.isHidden = !bubble.isHidden
        recover.delegate = self
        recover.isEnabled = bubble.isHidden
        recover.numberOfTouchesRequired = 2
        recover.numberOfTapsRequired = 2
        recover.cancelsTouchesInView = true
        view.addGestureRecognizer(recover)
        retry.setTitle("加载失败 · 点此返回安全入口重试",for:.normal)
        retry.backgroundColor = .secondarySystemBackground
        retry.layer.cornerRadius = 12
        retry.bounds.size = CGSize(width:288,height:56)
        retry.addTarget(self,action:#selector(reopen),for:.touchUpInside)
        launch.backgroundColor = .white
        launch.text = "T-FAMILY"
        launch.font = .systemFont(ofSize:35,weight:.black)
        launch.textAlignment = .center
        launch.textColor = .black
        launch.accessibilityLabel = "t-family 正在加载"
        launch.isHidden = true
        launch.isUserInteractionEnabled = true
        edge.delegate = self
        edge.maximumNumberOfTouches = 1
        edge.cancelsTouchesInView = false
        content.addGestureRecognizer(edge)
        for item in [launch,spinner,retry,bubble,restoreButton] { view.addSubview(item) }
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--fixture") { tabs = Tabs() }
        #endif
        select(tabs.selected)
    }

    /// 应对横竖屏和刘海变化，拖拽坐标始终限制在安全区中。
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // 竖屏借用底部安全区右侧，避开网页按钮和中间的系统手势条。
        let frame = view.safeAreaLayoutGuide.layoutFrame
        let height = min(44,max(28,view.safeAreaInsets.bottom))
        restoreButton.frame = CGRect(x:frame.maxX-66,y:view.bounds.maxY-height,width:52,height:height)
        launch.frame = frame
        lowerEdge.frame = CGRect(x:0,y:frame.maxY,width:view.bounds.width,height:view.bounds.height-frame.maxY)
        spinner.center = view.center
        retry.center = view.center
        let area = bubbleArea
        bubble.center = CGPoint(x:(prefs.object(forKey:"left") as? Bool ?? true) ? area.minX : area.maxX,
            y:area.minY + area.height * CGFloat(prefs.object(forKey:"ratio") as? Double ?? 0.15))
    }

    /// 在原网页容器之间切换，非当前页既不重建也不接收前台事件。
    @discardableResult func select(_ index: Int, popup: WKWebViewConfiguration? = nil, entry: URL? = nil) -> WKWebView? {
        guard tabs.items.indices.contains(index) else { return nil }
        tabs.selected = index
        let id = focused
        let old = pages[id]
        let web = old ?? makePage(popup)
        if old == nil {
            pages[id] = web
            if tabs.items[index].offset != nil && entry == nil && popup == nil { restorePosition.insert(id) }
            web.frame = content.bounds
            web.autoresizingMask = [.flexibleWidth,.flexibleHeight]
            content.addSubview(web)
            if let entry { web.load(URLRequest(url:entry)) }
            else if popup == nil { openEntry(web) }
        }
        for (key,page) in pages {
            page.isHidden = key != id
            if key != id { page.endEditing(true); page.pauseAllMediaPlayback(completionHandler:nil) }
        }
        bubble.accessibilityValue = "\(index+1)/\(tabs.items.count)"
        sync()
        paint()
        persist()
        return web
    }

    /// 模拟器验收只加载内置样例，不访问线上页面。
    func openEntry(_ web: WKWebView) {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--fixture") {
            web.loadHTMLString("<meta name='viewport' content='width=device-width'><style>:root{color-scheme:light dark}body{font:18px system-ui;padding:24px}input{width:90%;padding:12px}</style><h2>ACE 高会助手</h2><p>离线验收 · 标签 \(tabs.selected+1)</p><input placeholder='切换后保留输入'><div style='height:140vh'></div>末尾",baseURL:Site.home)
            return
        }
        #endif
        web.load(URLRequest(url:tabs.items[tabs.selected].url,timeoutInterval:30))
    }

    #if DEBUG && targetEnvironment(simulator)
    private let fixtureStart = ProcessInfo.processInfo.systemUptime
    private var fixtureResumes = 0
    private var measuring = false

    /// 仅记录离线模拟器的进度和毫秒，避免输出页面内容。
    private func mark(_ name: String, _ value: String) {
        let dir = FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0]
        try? value.write(to:dir.appendingPathComponent(name+".txt"),atomically:true,encoding:.utf8)
    }

    /// 热启动以 WebKit 确认原页面活动且输入未丢失为准。
    private func measureReturn() {
        guard measuring, let web = current else { return }
        let started = ProcessInfo.processInfo.systemUptime
        web.evaluateJavaScript("window.__tfamilyPageActive && document.querySelector('input').value === 'ACE-17'") { [weak self] raw,_ in
            guard let self, raw as? Bool == true else { return }
            self.fixtureResumes += 1
            self.mark("warm-\(self.fixtureResumes)",String((ProcessInfo.processInfo.systemUptime-started)*1000))
        }
    }

    /// 离线验证页面输入、标签上限、原视图复用、固定页和前后台。
    func smoke(_ web: WKWebView) {
        guard ProcessInfo.processInfo.arguments.contains("--fixture"), web === pages[tabs.items[0].id],
              tabs.items.count == 1 else { return }
        Task {
            let result = FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0].appendingPathComponent("ok.txt")
            mark("stage","input")
            let input = try await web.evaluateJavaScript("document.querySelector('input').value = 'ACE-17'")
            guard input as? String == "ACE-17" else { return }
            // 用 WebKit 同源模拟响应验证分片、类型桥接及错误传播，不发网络请求。
            mark("stage","bridge")
            for _ in 0..<60 {
                if active && docs[focused] != nil { break }
                try await Task.sleep(nanoseconds:50_000_000)
            }
            mark("stage","active=\(active), doc=\(docs[focused] != nil)")
            let ready = try await web.evaluateJavaScript("typeof window.aceChunk === 'function' && window.__tfamilyPageActive === true")
            guard ready as? Bool == true else { return }
            if ProcessInfo.processInfo.arguments.contains("--bench") {
                measuring = true
                mark("cold",String((ProcessInfo.processInfo.systemUptime-fixtureStart)*1000))
                return
            }
            // 只在离线模拟器注入交接，使用真实 WebKit 的前后台通知，不调用钱包。
            mark("stage","payment-return")
            guard let originalDoc = docs[focused] else { return }
            failed(web, URLError(.cancelled))
            guard !failures.contains(focused), docs[focused] == originalDoc else { return }
            _ = try await web.evaluateJavaScript("""
              window.aceOfflineReturns = 0;
              document.addEventListener('tfamily:page-activity', () => {
                if (window.__tfamilyPageActive) window.aceOfflineReturns++
              }); true
              """)
            let offlineOrigin = Origin(tab:focused,doc:originalDoc,id:"offline-payment")
            precondition(handoff.begin(offlineOrigin))
            precondition(!handoff.begin(offlineOrigin))
            foreground(false); foreground(false)
            foreground(true); foreground(true)
            let returnCount = try await web.evaluateJavaScript("window.aceOfflineReturns")
            guard (returnCount as? Int) == 1, handoff.origin == nil else { return }
            mark("stage","retry-hint")
            _ = try await web.evaluateJavaScript("""
              document.body.insertAdjacentHTML('beforeend','<span id="case" class="task-payment-action"><span class="payment-status-hint">订单未支付，可点击支付重试</span></span>'); true
              """)
            let shown: Bool = await withCheckedContinuation { done in
                web.callAsyncJavaScript("""
              const row = document.getElementById('case'), hint = row.firstChild;
              const paint = () => new Promise(resolve=>requestAnimationFrame(()=>requestAnimationFrame(()=>resolve())));
              await paint(); const hidden = hint.hidden && !hint.getClientRects().length;
              hint.textContent = '支付结果待确认'; await paint();
              const restored = !hint.hidden && !!hint.getClientRects().length;
              row.remove();
              const mask = document.createElement('div');
              mask.className = 'payment-help-mask';
              mask.innerHTML = '<section class="payment-help-dialog" role="dialog"><div class="payment-help-content"></div></section>';
              document.body.append(mask);
              mask.addEventListener('keydown', e=>{ if(e.key==='Escape') mask.remove() });
              await paint();
              const tip = mask.querySelectorAll('[data-ace-ios-note]').length===1;
              const stopped = !document.dispatchEvent(new Event('tfamily:back',{cancelable:true}));
              return hidden && restored && stopped && !mask.isConnected && tip;
              """,arguments:[:],in:nil,in:.page,completionHandler:{ value in
                    done.resume(returning:(try? value.get() as? Bool) == true)
                })
            }
            guard shown else { return }
            mark("stage","mock-response")
            _ = try await web.evaluateJavaScript("""
                window.fetch = async function() {
                    return new Response('abc',{status:200,headers:{
                        'Content-Length':'3','Content-Type':'text/csv',
                        'X-File-SHA256':'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad'
                    }})
                }; true
                """)
            guard let doc = docs[focused] else { return }
            var args: [String:Any] = ["key":doc,"id":"fixture","path":"/sjz-api/artist-tasks/12/export","mime":"text/csv","offset":0]
            mark("stage","chunk")
            let chunk = try await Transfer.readChunk(web,args)
            guard chunk["size"] as? Int == 3, chunk["chunk"] as? String == "YWJj" else { return }
            mark("stage","reject-old-doc")
            args["key"] = "expired"
            do { _ = try await Transfer.readChunk(web,args); return } catch { /* 旧文档必须被拒绝。 */ }
            mark("stage","tabs")
            for i in 1...7 {
                precondition(tabs.append(Site.family))
                select(i)
            }
            precondition(!tabs.append(Site.family))
            close(0)
            precondition(tabs.items.count == 8)
            for _ in 1...10 { select(7); select(0) }
            precondition(current === web)
            let value = try await web.evaluateJavaScript("document.querySelector('input').value")
            guard value as? String == "ACE-17" else { return }
            close(7)
            precondition(tabs.items.count == 7)
            try "fixture: async CSV + stale callback guard OK, input preserved, fixed tab retained, ninth denied, 10 tab switches, close OK, stale retry hidden and review restored, help back OK, payment resume once OK, live document retained OK".write(to:result,atomically:true,encoding:.utf8)
        }
    }
    #endif

    /// 只写脱敏白名单，绝不保存网页正文、支付信息或昵称。
    func persist() {
        for i in tabs.items.indices {
            let key = tabs.items[i].id
            if let url = pages[key]?.url, Site.allowed(url) {
                let safe = Site.bookmark(url,fixed:i == 0)
                if tabs.items[i].url != safe || safe != url { tabs.items[i].offset = nil }
                tabs.items[i].url = safe
            }
        }
        prefs.set(try? JSONEncoder().encode(tabs),forKey:"tabs.v1")
    }

    /// 恢复只允许原文档自行查询订单，不重建付款请求。
    func foreground(_ on: Bool) {
        guard on != active else { return }
        active = on
        if !on { persist(); handoff.leave() }
        if on {
            if let origin = handoff.resume() {
                shielded = true
                if docs[origin.tab] != origin.doc || origin.tab != focused {
                    note("请回到发起付款的原标签核对结果，确认前请勿重复付款。")
                }
            } else if handoff.origin == nil && prefs.bool(forKey:"unverified") && !shielded {
                shielded = true
                remind()
            } else if checkExport && presentedViewController == nil {
                checkExport = false
                interruptedExport()
            }
        }
        sync()
        #if DEBUG && targetEnvironment(simulator)
        if on { measureReturn() }
        #endif
    }

    /// 仅在前台没有付款提醒时提示导出中断，不保存文件内容和账号，也不重发导出请求。
    private func interruptedExport() {
        guard prefs.bool(forKey:"exportUnfinished"), presentedViewController == nil else { return }
        let alert = UIAlertController(title:"上次导出未确认完成",message:"请先检查“文件”中的保存位置；若文件不存在，请在原页面重新导出。",preferredStyle:.alert)
        alert.addAction(UIAlertAction(title:"知道了",style:.default){ _ in self.prefs.removeObject(forKey:"exportUnfinished") })
        present(alert,animated:true)
    }

    /// 崩溃恢复时明确要求用户自行核对，关闭提醒不代表支付成功。
    func remind() {
        guard presentedViewController == nil else { return }
        let panel = UIAlertController(title:"请核对上次付款",message:"请到原账号的订单列表核对，确认前请勿重复支付。",preferredStyle:.alert)
        panel.addAction(UIAlertAction(title:"稍后核对",style:.cancel))
        panel.addAction(UIAlertAction(title:"我已核对，清除提醒",style:.default){ _ in self.prefs.removeObject(forKey:"unverified") })
        present(panel,animated:true)
    }

    /// 标签的活动状态只由原生可见性决定。
    func sync() {
        reconcilePaint()
        paint()
        for (key,doc) in docs {
            emit(key,doc,"activity",["active":active && focused == key,"hidden":bubble.isHidden])
        }
    }

    /// 根据实际加载结果显示错误入口，避免遮挡其他已加载标签。
    func paint() {
        retry.isHidden = !failures.contains(focused)
        let loading = retry.isHidden && (current?.isLoading == true || paintDeadlines[focused] != nil)
        launch.isHidden = !(loading && waitingForPaint.contains(focused) && Site.familyPage(current?.url ?? tabs.items[tabs.selected].url))
        if loading && launch.isHidden { spinner.startAnimating() }
        else { spinner.stopAnimating() }
        let fallback = current?.themeColor ?? .systemBackground
        view.backgroundColor = launch.isHidden ? (edgeColors[focused]?.0 ?? fallback) : .white
        lowerEdge.backgroundColor = launch.isHidden ? (edgeColors[focused]?.1 ?? fallback) : .white
        setNeedsStatusBarAppearanceUpdate()
    }

    /// 失败后只访问已清洗入口；不能重放 POST 请求或支付 URL。
    @objc func reopen() {
        guard let current else { return }
        failures.remove(focused)
        openEntry(current)
        paint()
    }

    /// 移除子标签时释放网页及其文档关联。
    func close(_ index: Int) {
        guard tabs.items.indices.contains(index) else { return }
        let key = tabs.items[index].id
        guard key != handoff.origin?.tab, tabs.close(index) else { return }
        if let page = pages.removeValue(forKey:key) {
            page.uiDelegate = nil
            page.navigationDelegate = nil
            page.stopLoading()
            page.removeFromSuperview()
        }
        docs[key] = nil
        names[key] = nil
        finishPaint(key)
        navigationByTab[key] = nil
        edgeColors[key] = nil
        restorePosition.remove(key)
        drafts.clear(key)
        rebuilt.remove(key)
        failures.remove(key)
        select(tabs.selected)
    }

    /// 键盘弹出时避开输入区和发送按钮，关闭后恢复原来的相对位置。
    private var bubbleArea: CGRect {
        let safe = view.safeAreaLayoutGuide.layoutFrame
        let bottom = min(safe.maxY,view.keyboardLayoutGuide.layoutFrame.minY)
        let margin: CGFloat = bottom < safe.maxY-1 ? 110 : 32
        return CGRect(x:safe.minX+32,y:safe.minY+32,width:max(1,safe.width-64),
                      height:max(1,bottom-safe.minY-32-margin))
    }

    /// 拖动结束后吸附侧边并记住相对位置。
    @objc private func drag(_ pan: UIPanGestureRecognizer) {
        let box = bubbleArea
        let pt = pan.location(in:view)
        bubble.center = CGPoint(x:min(max(pt.x,box.minX),box.maxX),y:min(max(pt.y,box.minY),box.maxY))
        if pan.state == .ended || pan.state == .cancelled {
            prefs.set(pt.x < box.midX,forKey:"left")
            prefs.set(Double((bubble.center.y-box.minY)/max(1,box.height)),forKey:"ratio")
            view.setNeedsLayout()
        }
    }

    /// WebKit 的双指缩放不能抢走隐藏状态下的恢复手势。
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        gestureRecognizer === edge || (gestureRecognizer === recover && bubble.isHidden)
    }

    /// 双指双击、底部恢复键或站内设置均可恢复。
    @objc func reveal() {
        prefs.set(false,forKey:"hidden")
        bubble.isHidden = false
        restoreButton.isHidden = true
        recover.isEnabled = false
        sync()
    }

    /// 直接呈现可滚动的标签行；关闭后台标签不激活该标签。
    @objc func menu() {
        guard presentedViewController == nil else { return }
        let panel = UIViewController()
        panel.view.backgroundColor = .systemGroupedBackground
        let scroll = UIScrollView()
        let list = UIStackView()
        list.axis = .vertical
        list.spacing = 8
        panel.view.addSubview(scroll)
        scroll.addSubview(list)
        scroll.translatesAutoresizingMaskIntoConstraints = false
        list.translatesAutoresizingMaskIntoConstraints = false
        let frame = panel.view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo:frame.topAnchor,constant:22),
            scroll.bottomAnchor.constraint(equalTo:frame.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo:frame.leadingAnchor,constant:16),
            scroll.trailingAnchor.constraint(equalTo:frame.trailingAnchor,constant:-16),
            list.topAnchor.constraint(equalTo:scroll.contentLayoutGuide.topAnchor),
            list.bottomAnchor.constraint(equalTo:scroll.contentLayoutGuide.bottomAnchor,constant:-12),
            list.leadingAnchor.constraint(equalTo:scroll.contentLayoutGuide.leadingAnchor),
            list.trailingAnchor.constraint(equalTo:scroll.contentLayoutGuide.trailingAnchor),
            list.widthAnchor.constraint(equalTo:scroll.frameLayoutGuide.widthAnchor)])
        let title = UILabel()
        title.text = "标签页 · \(tabs.items.count)/8"
        title.font = .preferredFont(forTextStyle:.headline)
        list.addArrangedSubview(title)
        /// 关闭面板后按稳定 ID 查找目标，避免索引变化导致误关。
        func button(_ label:String, _ selected:Bool = false, _ action:@escaping () -> Void) -> UIButton {
            var config = selected ? UIButton.Configuration.filled() : UIButton.Configuration.gray()
            config.title = label
            config.titleLineBreakMode = .byTruncatingTail
            let control = UIButton(configuration:config,primaryAction:UIAction { [weak panel] _ in
                panel?.dismiss(animated:true,completion:action)
            })
            control.heightAnchor.constraint(greaterThanOrEqualToConstant:48).isActive = true
            return control
        }
        for (i,item) in tabs.items.enumerated() {
            let row = UIStackView()
            row.spacing = 6
            let pick = button("\(i+1) · " + tabName(i),i == tabs.selected) { [weak self] in
                if let self, let n = self.tabs.items.firstIndex(where:{$0.id == item.id}) { self.select(n) }
            }
            pick.contentHorizontalAlignment = .leading
            row.addArrangedSubview(pick)
            if i > 0 {
                let remove = button("×") { [weak self] in
                    if let self, let n = self.tabs.items.firstIndex(where:{$0.id == item.id}) { self.close(n) }
                }
                remove.widthAnchor.constraint(equalToConstant:48).isActive = true
                remove.accessibilityLabel = "关闭第\(i+1)个标签"
                remove.isEnabled = item.id != handoff.origin?.tab
                row.addArrangedSubview(remove)
            }
            list.addArrangedSubview(row)
        }
        let actions = UIStackView()
        actions.spacing = 6
        actions.distribution = .fillEqually
        for (name,url) in [("新建 t-family",Site.family),("新建邮箱",Site.mail)] {
            let create = button(name) { [weak self] in
                guard let self, self.tabs.append(url) else { return }
                self.select(self.tabs.selected)
            }
            create.isEnabled = tabs.items.count < Tabs.limit
            actions.addArrangedSubview(create)
        }
        list.addArrangedSubview(actions)
        list.addArrangedSubview(button("更多操作 · 返回、隐藏与设置") { [weak self] in self?.moreActions() })
        list.addArrangedSubview(button("完成") {})
        panel.sheetPresentationController?.prefersGrabberVisible = true
        present(panel,animated:true)
    }

    /// 低频操作保留原确认逻辑。
    private func moreActions() {
        guard presentedViewController == nil else { return }
        let sheet = UIAlertController(title:"ACE " + version,message:nil,preferredStyle:.actionSheet)
        sheet.addAction(UIAlertAction(title:"返回上一页",style:.default){ _ in self.back() })
        sheet.addAction(UIAlertAction(title:"回到当前标签入口",style:.default){ _ in self.reopen() })
        sheet.addAction(UIAlertAction(title:"检查 iOS 更新",style:.default){ _ in self.checkUpdate(nil) })
        sheet.addAction(UIAlertAction(title:"隐藏悬浮按钮（双指双击或点右下角恢复）",style:.default){ _ in
            self.confirmHide()
        })
        if prefs.bool(forKey:"unverified") { sheet.addAction(UIAlertAction(title:"核对上次付款",style:.default){ _ in self.remind() }) }
        if tabs.selected > 0 {
            let original = focused
            sheet.addAction(UIAlertAction(title:"关闭当前标签",style:.destructive){ _ in
                if self.focused == original { self.close(self.tabs.selected) }
            })
        }
        sheet.addAction(UIAlertAction(title:"取消",style:.cancel))
        sheet.popoverPresentationController?.sourceView = bubble
        present(sheet,animated:true)
    }

    /// 固定入口不随当前账号改名；序号区分同名账号。
    private func tabName(_ index: Int) -> String {
        if index == 0 { return "数据组" }
        let item = tabs.items[index]
        return names[item.id] ?? (item.url.host == Site.home.host ? "t-family" : "邮箱")
    }

    /// 仅接管网页左缘单指右滑；系统手势和纵向列表保持原样。
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if gestureRecognizer !== edge { return true }
        guard active, presentedViewController == nil, let page = current,
              touch.location(in:content).x <= 24, Site.bridge(page.url), docs[focused] != nil else { return false }
        edgeSource = page
        edgeDocument = docs[focused]
        return true
    }

    /// 侧滑与菜单共用可取消的网页返回，先关闭弹窗而非跳过退出确认。
    @objc private func edgeBack(_ edge: UIPanGestureRecognizer) {
        let distance = edge.translation(in:content)
        guard edge.state == .ended, active, presentedViewController == nil, let page = edgeSource,
              current === page, let document = edgeDocument, docs[focused] == document,
              distance.x > min(96,content.bounds.width * 0.24), distance.x > 2*abs(distance.y) else { return }
        back()
    }

    /// 单独按下 Ctrl 切换入口，组合键不触发。
    func toggleBubble() {
        if bubble.isHidden { reveal(); return }
        bubble.isHidden = true
        restoreButton.isHidden = false
        recover.isEnabled = true
        prefs.set(true,forKey:"hidden")
        sync()
    }

    /// 明示恢复入口并允许取消；只在确认之后持久化。
    private func confirmHide() {
        let alert = UIAlertController(title:"隐藏悬浮按钮？",message:"点击右下角恢复，或双指双击页面。也可以长按底栏“我的”恢复。",preferredStyle:.alert)
        alert.addAction(UIAlertAction(title:"取消",style:.cancel))
        alert.addAction(UIAlertAction(title:"隐藏",style:.default){ _ in
            self.bubble.isHidden = true
            self.restoreButton.isHidden = false
            self.recover.isEnabled = true
            self.prefs.set(true,forKey:"hidden")
            self.sync()
        })
        present(alert,animated:true)
    }

    /// 优先交还网页关闭浮层，再处理浏览历史。
    private func back() {
        guard let page = current else { return }
        let doc = docs[focused]
        page.evaluateJavaScript("document.dispatchEvent(new Event('tfamily:back',{cancelable:true}))"){ [weak self, weak page] result,_ in
            guard let self, let page, page === self.current, self.docs[self.focused] == doc,
                  self.active, result as? Bool == true else { return }
            if page.canGoBack { page.goBack() }
            else if self.tabs.selected != 0 { self.close(self.tabs.selected) }
        }
    }

    /// 只显示固定业务文案，不显示异常对象和原始链接。
    func note(_ text: String) {
        guard presentedViewController == nil else { return }
        let alert = UIAlertController(title:"ACE 高会助手",message:text,preferredStyle:.alert)
        alert.addAction(UIAlertAction(title:"知道了",style:.default))
        present(alert,animated:true)
    }
}

extension UIColor {
    /// 选择与网页色调对比的系统栏文字。
    var isDark: Bool {
        var white: CGFloat = 0
        getWhite(&white,alpha:nil)
        return white < 0.55
    }
}
