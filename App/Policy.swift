import Foundation

/// 仅允许已登记的 HTTPS 页面；付款入口永远不能成为可恢复的页面。
enum Site {
    static let home = URL(string:"https://tfamily.sdfj.org/sjz/")!
    static let family = URL(string:"https://tfamily.sdfj.org/web/")!
    static let mail = URL(string:"https://mail.sdfj.org/")!
    static let hosts: Set<String> = ["tfamily.sdfj.org","mail.sdfj.org","mail.t-family.win"]

    /// 禁止把带用户名、密码或非标准端口的地址视为站内页面。
    static func https(_ url: URL) -> Bool {
        url.scheme == "https" && url.user == nil && url.password == nil && (url.port ?? 443) == 443
    }

    /// 核对顶层导航，不允许后缀匹配或普通 HTTP。
    static func allowed(_ url: URL) -> Bool {
        https(url) && hosts.contains(url.host ?? "")
    }

    /// 邮箱 HTML 正文由收件箱内的无脚本 srcdoc 子框架展示；不授予顶层、弹窗或业务桥权限。
    static func mailBodyFrame(_ target: URL, page: URL?, mainFrame: Bool?) -> Bool {
        guard mainFrame == false, target.absoluteString == "about:srcdoc",
              let page, allowed(page) else { return false }
        let standaloneInbox = (page.host == mail.host || page.host == "mail.t-family.win") && page.path == "/inbox"
        let groupInbox = page.host == home.host && page.path == "/sjz/mail/messages"
        return standaloneInbox || groupInbox
    }

    /// 邮箱子站只有页面浏览能力，没有原生业务桥权限。
    static func bridge(_ url: URL?) -> Bool {
        guard let url else { return false }
        return allowed(url) && url.host == home.host && (url.path.hasPrefix("/web/") || url.path.hasPrefix("/sjz/") || ["/web","/sjz","/"].contains(url.path))
    }

    /// URL.path 可能去除目录末尾斜杠；仅接受模块根和它的子路由。
    static func familyPage(_ url: URL?) -> Bool {
        guard let url, bridge(url) else { return false }
        return url.path == "/web" || url.path.hasPrefix("/web/")
    }

    /// 保留与网页一致的边界，不把 /sjz-api 识别为可导出的页面。
    static func groupPage(_ url: URL?) -> Bool {
        guard let url, bridge(url) else { return false }
        return url.path == "/sjz" || url.path.hasPrefix("/sjz/")
    }

    /// 冷恢复仅保留只读路由，只保留白名单定位值，丢弃登录票据、订单详情或付款入口。
    static func bookmark(_ url: URL?, fixed: Bool) -> URL {
        let fallback = fixed ? home : family
        guard let url, allowed(url) else { return fallback }
        if fixed && (url.host != home.host || !url.path.hasPrefix("/sjz/")) { return home }
        if url.host != home.host { return URL(string:"https://" + url.host! + "/")! }
        let safe = ["/web/home","/web/family","/web/mine","/web/mine/orders","/sjz/accounts","/sjz/accounts-a2","/sjz/tasks","/sjz/batch-orders","/sjz/mail/mailboxes","/sjz/mail/messages","/sjz/orders","/sjz/high-member-data","/sjz/mailboxes"]
        let detail = url.path.range(of:"^/sjz/high-member-data/(artists|dynamics)/[1-9][0-9]{0,18}$",options:.regularExpression) != nil
        guard safe.contains(url.path) || detail else { return fallback }
        // 工作台只保留唯一、有效的正整数编号，重新进入时网页仍执行权限检查。
        let base = "https://tfamily.sdfj.org" + url.path
        // 仅恢复已知来源、指标和快照日期，不能把千岛的艺人编号当作自研数据读取。
        if url.path == "/sjz/high-member-data" || url.path.hasPrefix("/sjz/high-member-data/artists/") {
            let query = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems ?? []
            let artist = url.path.contains("/artists/")
            var result = URLComponents(string:base)
            var kept = [URLQueryItem]()
            for key in ["source","metric","at"] {
                let fields = query.filter { $0.name == key }
                guard fields.count == 1, let value = fields[0].value else { continue }
                if (key == "source" && ["TFAMILY","QIANDAO"].contains(value)) ||
                    (artist && key == "metric" && ["INTERACTION","COLLECT","LIKE","COMMENT","VIEW"].contains(value)) ||
                    (artist && key == "at" && value.range(of:"^[0-9]{4}-[0-9]{2}-[0-9]{2}[T ][0-9]{2}:[0-9]{2}(:[0-9]{2})?$",options:.regularExpression) != nil) {
                    kept.append(URLQueryItem(name:key,value:value))
                }
            }
            if !kept.isEmpty { result?.queryItems = kept }
            return result?.url ?? fallback
        }
        if url.path == "/sjz/batch-orders",
           let ids = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems?.filter({ $0.name == "taskId" }),
           ids.count == 1, let value = ids[0].value,
           let id = UInt64(value), id > 0, id <= 9007199254740991, String(id) == value {
            return URL(string:base + "?taskId=" + value) ?? fallback
        }
        return URL(string:base) ?? fallback
    }

    static let alipayCallback = "acehighmemberiospay"

    /// 兼容现有网页的外层编码，只解开一次，不拆解重组商户原始签名。
    static func alipayOrder(_ url: URL) -> String? {
        guard url.scheme == "alipays", payment(url),
              let body = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems?.first(where:{$0.name=="orderSuffix"})?.value,
              validOrder(body) else { return nil }
        return body
    }

    /// 只接收标准 APP 支付订单；是否实际支付仍由既有后端复核。
    static func validOrder(_ body: String) -> Bool {
        guard (1...32768).contains(body.utf8.count), body.rangeOfCharacter(from:.controlCharacters)==nil else { return false }
        let fields = body.split(separator:"&",omittingEmptySubsequences:false)
        var keys = Set<String>()
        for field in fields {
            let pair = field.split(separator:"=",maxSplits:1,omittingEmptySubsequences:false)
            guard pair.count == 2, !pair[0].isEmpty, keys.insert(String(pair[0])).inserted else { return false }
            if pair[0] == "method" && pair[1] != "alipay.trade.app.pay" { return false }
            if pair[0] == "sign" && pair[1].isEmpty { return false }
        }
        return keys.contains("method") && keys.contains("sign")
    }

    /// 回调只交给 SDK，不采信 URL 中的金额、结果或订单归属。
    static func isCallback(_ url: URL) -> Bool {
        url.scheme == alipayCallback && url.host == "safepay" && url.user == nil &&
            url.password == nil && url.port == nil && url.fragment == nil && url.absoluteString.utf8.count <= 100000
    }

    /// 仅白名单支付协议能进入对应通道。
    static func payment(_ url: URL) -> Bool {
        guard url.absoluteString.utf8.count < 100_000, url.user == nil, url.password == nil,
              url.port == nil, url.fragment == nil, let items = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems,
              Set(items.map(\.name)).count == items.count, items.allSatisfy({ !($0.value ?? "").isEmpty }) else { return false }
        let keys = Set(items.map(\.name))
        if url.scheme == "alipays" && url.host == "platformapi" && url.path == "/startapp" {
            return keys == ["appId","orderSuffix"] && items.contains { $0.name == "appId" && $0.value == "20000125" }
        }
        return url.scheme == "weixin" && url.host == "app"
            && url.path.range(of:"^/wx[A-Za-z0-9]{16}/pay/?$",options:.regularExpression) != nil
            && keys == ["nonceStr","package","partnerId","prepayId","timeStamp","sign","signType"]
    }

    /// 按任务编号生成站内下载地址；网页不能指定导出文件的任意路径。
    static func exportPath(_ type: String, _ id: String) -> String? {
        guard id.range(of:"^[1-9][0-9]{0,18}$",options:.regularExpression) != nil else { return nil }
        switch type {
        case "order": return "/sjz-api/managed-orders/exports/\(id)/download"
        case "vip": return "/sjz-api/tasks/vip-redeem/\(id)/export"
        case "artist": return "/sjz-api/artist-tasks/\(id)/export"
        default: return nil
        }
    }
}

/// 会话数据只留在 WebKit 内存，磁盘记录只包含页签顺序和脱敏入口。
struct Tabs: Codable {
    struct Item: Codable {
        let id: UUID
        var url: URL
        var parent: UUID? = nil
        var offset: Int? = nil
    }
    var items = [Item(id:UUID(),url:Site.home)]
    var selected = 0
    static let limit = 8

    /// 创建后立即选中；达到容量时不牺牲既有标签。
    mutating func append(_ url: URL) -> Bool {
        guard items.count < Self.limit else { return false }
        let opener = items[selected].id
        items.append(Item(id:UUID(),url:Site.bookmark(url,fixed:false),parent:opener))
        selected = items.count - 1
        return true
    }

    /// 固定页不可关闭，删除前方标签后保持原选择。
    mutating func close(_ index: Int) -> Bool {
        guard index > 0, items.indices.contains(index) else { return false }
        let target = selected == index ? items[index].parent : items[selected].id
        let removed = items.remove(at:index)
        for i in items.indices where items[i].parent == removed.id {
            items[i].parent = removed.parent
        }
        selected = items.firstIndex(where: { $0.id == target }) ?? 0
        return true
    }

    /// 严格验证磁盘上的版本数据，任何异常均回到安全首页。
    static func restore(_ data: Data?) -> Tabs {
        guard let data, var saved = try? JSONDecoder().decode(Self.self,from:data),
              saved.items.indices.contains(saved.selected), saved.items.count <= limit,
              Set(saved.items.map(\.id)).count == saved.items.count else { return Tabs() }
        for index in saved.items.indices {
            // 只接受指向已存在且先创建标签的引用，兼容没有 parent 的旧快照。
            let parent = saved.items[index].parent
            if !saved.items.prefix(index).contains(where:{ $0.id == parent }) {
                saved.items[index].parent = nil
            }
            let original = saved.items[index].url
            let safe = Site.bookmark(original,fixed:index == 0)
            if original != safe || !Site.bridge(safe) || !(1...1000000).contains(saved.items[index].offset ?? 0) {
                saved.items[index].offset = nil
            }
            saved.items[index].url = safe
        }
        return saved
    }
}
struct Origin: Equatable {
    let tab: UUID
    let doc: String
    let id: String
}

/// 记录系统交接，不持有订单参数，不根据回跳声明成功。
struct Handoff {
    private(set) var origin: Origin?
    private var away = false

    /// 系统尚未返回前，全局只允许一次外部交接。
    mutating func begin(_ source: Origin) -> Bool {
        guard origin == nil else { return false }
        origin = source
        away = false
        return true
    }

    /// 必须已发生离开事件，才允许处理恢复事件。
    mutating func leave() { away = origin != nil }

    /// 同一次交接只消费一次。
    mutating func resume() -> Origin? {
        guard away else { return nil }
        defer { away = false; origin = nil }
        return origin
    }

    /// 迟到的打开失败不能取消另一个请求。
    mutating func cancel(_ source: Origin) {
        if origin == source { origin = nil; away = false }
    }
}

/// 草稿只接受受信泡泡会话，键不含网址、票据或用户资料。
struct BubbleDrafts {
    let directory: URL
    private struct Entry: Codable {
        let scope: String
        let text: String
        let saved: Date
    }

    /// 缓存允许系统回收，不参与 iCloud 备份。
    init(directory: URL = FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)[0]) {
        self.directory = directory.appendingPathComponent("ACE-Bubble-v1",isDirectory:true)
    }

    /// 逐一核对路由和会话，禁止同名参数、跨艺人或其他表单访问。
    static func valid(_ scope: String, _ url: URL?) -> Bool {
        guard let url, Site.familyPage(url), scope.utf8.count <= 108,
              scope.range(of:"^[1-9][0-9]{0,18}:[1-9][0-9]{0,18}:[A-Za-z0-9_-]{1,64}$",options:.regularExpression) != nil,
              let query = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems else { return false }
        let parts = scope.split(separator:":").map(String.init)
        let owner = query.filter { $0.name == "meUserId" }
        return url.path == "/web/bubble/chat/" + parts[1] &&
            query.filter { $0.name == "chatId" }.map(\.value) == [parts[2]] &&
            (owner.isEmpty || owner.map(\.value) == [parts[0]])
    }

    /// 每标签独立文件，只保留最近一天的八份草稿。
    private func file(_ tab: UUID) -> URL { directory.appendingPathComponent(tab.uuidString) }
    private func entries(_ tab: UUID, _ now: Date) -> [Entry] {
        guard let data = try? Data(contentsOf:file(tab)), data.count <= 262144,
              let list = try? JSONDecoder().decode([Entry].self,from:data) else { return [] }
        return list.filter { (0..<86400).contains(now.timeIntervalSince($0.saved)) }
    }
    /// 读不续期。
    func read(_ tab: UUID, _ scope: String, now: Date = Date()) -> String {
        entries(tab,now).first { $0.scope == scope }?.text ?? ""
    }
    /// 空输入删除；任何写入错误都不应让旧文本重新出现。
    func save(_ tab: UUID, _ scope: String, _ text: String, now: Date = Date()) {
        guard text.count <= 200, text.utf8.count <= 4096 else { return }
        var list = entries(tab,now).filter { $0.scope != scope }
        if !text.isEmpty { list.insert(Entry(scope:scope,text:text,saved:now),at:0) }
        if list.isEmpty { clear(tab); return }
        do {
            try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
            let data = try JSONEncoder().encode(Array(list.prefix(8)))
            try data.write(to:file(tab),options:[.atomic,.completeFileProtection])
        } catch { clear(tab) }
    }
    /// 关闭或退出时只清理本标签。
    func clear(_ tab: UUID) { try? FileManager.default.removeItem(at:file(tab)) }
    /// 冷启动只清理专属目录下未用、损坏或过期文件。
    func prune(_ tabs: Set<UUID>) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath:directory.path) else { return }
        for name in names {
            guard let tab = UUID(uuidString:name) else { continue }
            if !tabs.contains(tab) || entries(tab,Date()).isEmpty { clear(tab) }
        }
    }
}

/// 版本检测只允许静态分发站上的无查询参数 IPA。
struct ReleaseInfo: Decodable {
    let version: String
    let sha256: String
    let url: URL
    var valid: Bool {
        Site.https(url) && url.host == "static.sdfj.org" && url.query == nil && url.fragment == nil
            && url.path.range(of:"^/ios/[a-zA-Z0-9_-][a-zA-Z0-9_.-]*[.]ipa$",options:.regularExpression) != nil
            && version.range(of:"^[0-9]{1,5}[.][0-9]{1,5}[.][0-9]{1,5}$",options:.regularExpression) != nil
            && sha256.count == 64 && sha256.allSatisfy { $0.isHexDigit }
    }
}
